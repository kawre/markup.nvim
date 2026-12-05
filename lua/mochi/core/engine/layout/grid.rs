//! CSS grid: fixed, auto and fractional tracks, spans and auto placement.

use super::anonymous::{self, Unit};
use super::flex::offsets;
use super::{Constraints, Space, Strategy, share};
use crate::engine::style::{Align, Direction, Distribute, Length, Track};
use crate::engine::tree::{Index, Size, Tree};

pub struct Grid;

struct Placed {
    unit: Unit,
    column: usize,
    row: usize,
    column_span: usize,
    row_span: usize,
}

/// Remembers which cells are taken. It grows as implicit tracks appear.
#[derive(Default)]
struct Occupancy {
    columns: usize,
    rows: usize,
    taken: std::collections::HashSet<(usize, usize)>,
}

impl Occupancy {
    fn free(&self, placed: &Placed) -> bool {
        (placed.row..placed.row + placed.row_span).all(|row| {
            (placed.column..placed.column + placed.column_span)
                .all(|column| !self.taken.contains(&(row, column)))
        })
    }

    fn take(&mut self, placed: &Placed) {
        self.columns = self.columns.max(placed.column + placed.column_span);
        self.rows = self.rows.max(placed.row + placed.row_span);
        for row in placed.row..placed.row + placed.row_span {
            for column in placed.column..placed.column + placed.column_span {
                self.taken.insert((row, column));
            }
        }
    }
}

/// Places items: fully explicit ones first, then the rest in flow order.
fn place_items(
    tree: &mut Tree,
    node: Index,
    columns: usize,
    rows: usize,
    flow: Direction,
) -> (Vec<Placed>, Occupancy) {
    let children = anonymous::items(tree, node);

    let mut grid = Occupancy {
        columns,
        rows,
        ..Occupancy::default()
    };

    let mut placed = Vec::with_capacity(children.len());
    let mut automatic = Vec::new();

    for unit in children {
        let extra = unit.style(tree).extra();
        let (column, row) = (extra.column, extra.row);
        let (column_span, row_span) = (extra.column_span, extra.row_span);
        let item = Placed {
            unit,
            column: column.map_or(0, |column| (column - 1).max(0) as usize),
            row: row.map_or(0, |row| (row - 1).max(0) as usize),
            column_span: column_span.max(1) as usize,
            row_span: row_span.max(1) as usize,
        };

        if column.is_some() && row.is_some() {
            grid.take(&item);
            placed.push(item);
        } else {
            automatic.push((item, column.is_some(), row.is_some()));
        }
    }

    // The flow walks one axis and wraps on the other, which has a fixed size.
    let wrap_at = match flow {
        Direction::Row => grid.columns.max(1),
        Direction::Column => grid.rows.max(1),
    };
    let (mut major, mut minor) = (0, 0);

    for (mut item, fixed_column, fixed_row) in automatic {
        let span = match flow {
            Direction::Row => item.column_span,
            Direction::Column => item.row_span,
        };

        loop {
            let (row, column) = match flow {
                Direction::Row => (major, minor),
                Direction::Column => (minor, major),
            };
            if !fixed_row {
                item.row = row;
            }
            if !fixed_column {
                item.column = column;
            }

            let fits = minor + span <= wrap_at || minor == 0;
            if fits && grid.free(&item) {
                break;
            }

            minor += 1;
            if minor >= wrap_at {
                minor = 0;
                major += 1;
            }
        }

        grid.take(&item);
        placed.push(item);
    }

    (placed, grid)
}

/// What one item asks of the tracks it covers.
struct Contribution {
    start: usize,
    span: usize,
    size: i32,
    /// The narrowest the item can be, which a fraction track does not go
    /// below, as CSS `1fr` is `minmax(auto, 1fr)`.
    min: i32,
}

/// Sizes tracks as CSS grid does, for one axis.
///
/// Each track starts at the narrowest its items can be, and may grow up to
/// what they would like: `auto` up to their natural size, a fixed track not at
/// all. With room to spare, `auto` tracks grow towards that, then fractions
/// share what is left, never narrower than their content. `fill` lets `auto`
/// tracks take what is still left, as CSS stretches them. Without `available`,
/// as when measuring a grid's own natural size, every track takes what its
/// items would like.
fn size_tracks(
    tracks: &[Track],
    count: usize,
    gap: i32,
    available: Option<i32>,
    fill: bool,
    contributions: &[Contribution],
) -> (Vec<i32>, Vec<f32>) {
    let track = |position: usize| tracks.get(position).copied().unwrap_or(Track::Auto);
    let fraction = |position: usize| match track(position) {
        Track::Fr(fraction) => fraction,
        _ => 0.0,
    };
    let sized_by_content = |position: usize| !matches!(track(position), Track::Cells(_));

    // The least and the most each track wants.
    let mut base: Vec<i32> = (0..count)
        .map(|position| match track(position) {
            Track::Cells(cells) => cells,
            _ => 0,
        })
        .collect();
    let mut limit = base.clone();

    for item in contributions.iter().filter(|item| item.span == 1) {
        if item.start < count && sized_by_content(item.start) {
            base[item.start] = base[item.start].max(item.min);
            limit[item.start] = limit[item.start].max(item.size);
        }
    }

    // Spanning items only add what the tracks they cover are missing.
    for item in contributions.iter().filter(|item| item.span > 1) {
        let range = item.start..(item.start + item.span).min(count);
        let growable: Vec<usize> = range
            .clone()
            .filter(|&position| sized_by_content(position))
            .collect();
        if growable.is_empty() {
            continue;
        }
        let gaps = gap * (item.span as i32 - 1);
        for (sizes, wanted) in [(&mut base, item.min), (&mut limit, item.size)] {
            let missing = wanted - sizes[range.clone()].iter().sum::<i32>() - gaps;
            if missing > 0 {
                let shares = share(missing, &vec![1.0; growable.len()]);
                for (&position, extra) in growable.iter().zip(shares) {
                    sizes[position] += extra;
                }
            }
        }
    }
    for position in 0..count {
        limit[position] = limit[position].max(base[position]);
    }

    let Some(available) = available else {
        // All flexible tracks use the same fraction at max-content size.
        let per = (0..count)
            .filter(|&p| fraction(p) > 0.0)
            .map(|p| limit[p] as f32 / fraction(p).max(1.0))
            .fold(0.0, f32::max);
        for (p, size) in limit.iter_mut().enumerate() {
            *size = (*size).max((per * fraction(p)).round() as i32);
        }
        let exact = limit.iter().map(|&size| size as f32).collect();
        return (limit, exact);
    };
    let gaps = gap * (count as i32 - 1).max(0);

    // Room to spare goes to the tracks that would like more, up to that.
    let mut sizes = base.clone();
    // What fractions share, before whole cells round it.
    let mut shared: Vec<Option<f32>> = vec![None; count];
    let mut free = available - gaps - sizes.iter().sum::<i32>();
    loop {
        let growing: Vec<usize> = (0..count)
            .filter(|&p| fraction(p) <= 0.0 && sizes[p] < limit[p])
            .collect();
        if free <= 0 || growing.is_empty() {
            break;
        }
        let shares = share(free, &vec![1.0; growing.len()]);
        let mut spent = 0;
        for (&position, extra) in growing.iter().zip(shares) {
            let grown = extra.min(limit[position] - sizes[position]);
            sizes[position] += grown;
            spent += grown;
        }
        if spent == 0 {
            break;
        }
        free -= spent;
    }

    let fractions: Vec<f32> = (0..count).map(fraction).collect();
    if fractions.iter().sum::<f32>() > 0.0 {
        // As CSS finds the size of a fraction: a track whose content would not
        // fit its share keeps the content's size, and the rest share the rest.
        let rigid: i32 = (0..count)
            .filter(|&p| fractions[p] <= 0.0)
            .map(|p| sizes[p])
            .sum();
        let mut frozen: Vec<bool> = fractions.iter().map(|&f| f <= 0.0).collect();
        loop {
            let left = available
                - gaps
                - rigid
                - (0..count)
                    .filter(|&p| fractions[p] > 0.0 && frozen[p])
                    .map(|p| base[p])
                    .sum::<i32>();
            let weight: f32 = (0..count)
                .filter(|&p| !frozen[p])
                .map(|p| fractions[p])
                .sum();
            if weight <= 0.0 {
                break;
            }
            let per = left.max(0) as f32 / weight;
            let mut changed = false;
            for position in 0..count {
                if !frozen[position] && (base[position] as f32) > fractions[position] * per {
                    frozen[position] = true;
                    changed = true;
                }
            }
            if !changed {
                let weights: Vec<f32> = (0..count)
                    .map(|p| if frozen[p] { 0.0 } else { fractions[p] })
                    .collect();
                for (position, extra) in share(left.max(0), &weights).into_iter().enumerate() {
                    if !frozen[position] {
                        sizes[position] = extra;
                        shared[position] = Some(left.max(0) as f32 * weights[position] / weight);
                    }
                }
                break;
            }
        }
    } else if fill && free > 0 {
        // Without fractions, what is still left stretches `auto` tracks.
        let weights: Vec<f32> = (0..count)
            .map(|p| if track(p) == Track::Auto { 1.0 } else { 0.0 })
            .collect();
        if weights.iter().sum::<f32>() > 0.0 {
            for (size, extra) in sizes.iter_mut().zip(share(free, &weights)) {
                *size += extra;
            }
        }
    }

    let exact = sizes
        .iter()
        .zip(shared)
        .map(|(&size, shared)| shared.unwrap_or(size as f32))
        .collect();
    (sizes, exact)
}

/// Whether an item fills the width of its area: stretched, with no width of
/// its own. Otherwise it is as wide as its content, up to the area.
fn stretches_x(tree: &Tree, item: &Placed, justify_items: Align) -> bool {
    let style = item.unit.style(tree);
    let justify = style.extra().justify_self.unwrap_or(justify_items);
    justify == Align::Stretch && style.width == Length::Auto
}

/// Whether leftover space stretches `auto` tracks, as CSS's `normal` and
/// `stretch` do.
fn stretches(mode: Distribute) -> bool {
    matches!(mode, Distribute::Normal | Distribute::Stretch)
}

/// Where each track starts, after the space `spaces` puts before it.
fn starts(sizes: &[i32], gap: i32, spaces: &[i32]) -> Vec<i32> {
    let mut position = 0;
    sizes
        .iter()
        .zip(spaces)
        .map(|(size, space)| {
            position += space;
            let start = position;
            position += size + gap;
            start
        })
        .collect()
}

fn area(sizes: &[i32], start: usize, span: usize, gap: i32) -> i32 {
    let end = (start + span).min(sizes.len());
    sizes[start.min(end)..end].iter().sum::<i32>()
        + gap * (end.saturating_sub(start) as i32 - 1).max(0)
}

/// The cells whole cells add to an item's area past the share it has, which
/// its content does not wrap into.
fn inset(sizes: &[i32], exact: &[f32], item: &Placed, gap: i32) -> i32 {
    let end = (item.column + item.column_span).min(exact.len());
    let start = item.column.min(end);
    let share = exact[start..end].iter().sum::<f32>()
        + (gap * (end.saturating_sub(start) as i32 - 1).max(0)) as f32;
    // A little past a whole cell still counts as it, as float sums drift.
    let whole = (share + 0.001).floor() as i32;
    (area(sizes, item.column, item.column_span, gap) - whole).max(0)
}

fn total(sizes: &[i32], gap: i32) -> i32 {
    sizes.iter().sum::<i32>() + gap * (sizes.len() as i32 - 1).max(0)
}

impl Strategy for Grid {
    fn arrange(&self, tree: &mut Tree, node: Index, space: Space) -> Size {
        let style = &tree.node(node).style;
        let extra = style.extra();

        let column_tracks = extra.columns.clone();
        let row_tracks = extra.rows.clone();
        let flow = extra.auto_flow;
        let (justify_items, align_items) = (extra.justify_items, extra.align);
        let (justify, align_content) = (extra.justify, extra.align_content);
        let row_gap = extra.row_gap.max(style.spacing);
        let column_gap = extra.column_gap.max(style.spacing);

        let (items, grid) = place_items(
            tree,
            node,
            column_tracks.len().max(1),
            row_tracks.len(),
            flow,
        );

        let widths: Vec<Contribution> = items
            .iter()
            .map(|item| Contribution {
                start: item.column,
                span: item.column_span,
                size: item
                    .unit
                    .size(
                        tree,
                        Constraints {
                            shares_as_auto: true,
                            ..Constraints::intrinsic(space.width)
                        },
                    )
                    .width,
                // As CSS's automatic minimum, which a scroll container does
                // not have: zero, unless it has a width of its own.
                min: if item.unit.style(tree).extra().scrolls
                    && item.unit.style(tree).width == Length::Auto
                {
                    0
                } else {
                    let constraints = Constraints {
                        shares_as_auto: true,
                        ..Constraints::min_content()
                    };
                    item.unit.size(tree, constraints).width
                },
            })
            .collect();

        let available_width = space.can_wrap().then_some(space.width);
        let (columns, exact_columns) = if space.intrinsic {
            // As CSS sizes a grid by its content: fractions take what their
            // items need, and only share space past that when it is short.
            let natural = size_tracks(
                &column_tracks,
                grid.columns,
                column_gap,
                None,
                false,
                &widths,
            );
            match available_width {
                Some(width) if total(&natural.0, column_gap) > width => size_tracks(
                    &column_tracks,
                    grid.columns,
                    column_gap,
                    Some(width),
                    false,
                    &widths,
                ),
                _ => natural,
            }
        } else {
            size_tracks(
                &column_tracks,
                grid.columns,
                column_gap,
                available_width,
                stretches(justify),
                &widths,
            )
        };

        let heights: Vec<Contribution> = items
            .iter()
            .map(|item| {
                let width = area(&columns, item.column, item.column_span, column_gap);
                // As wide as it is laid out below, so its row holds it.
                let stretch_x = stretches_x(tree, item, justify_items);
                let inset = inset(&columns, &exact_columns, item, column_gap);
                let constraints = Constraints {
                    exact_width: stretch_x.then_some(width),
                    wrap_inset: if stretch_x { inset } else { 0 },
                    intrinsic: !stretch_x,
                    fit: !stretch_x,
                    shares_as_auto: space.shares_as_auto,
                    ..Constraints::available(if stretch_x { width } else { width - inset })
                };
                let height = item.unit.size(tree, constraints).height;
                Contribution {
                    start: item.row,
                    span: item.row_span,
                    size: height,
                    min: height,
                }
            })
            .collect();

        let (rows, _) = size_tracks(
            &row_tracks,
            grid.rows,
            row_gap,
            space.height,
            stretches(align_content),
            &heights,
        );

        // What the tracks leave of the grid, spread as `justify` and
        // `align_content` say.
        let column_spaces = match available_width {
            Some(width) if !space.intrinsic => {
                offsets(width - total(&columns, column_gap), columns.len(), justify)
            }
            _ => vec![0; columns.len()],
        };
        let row_spaces = match space.height {
            Some(height) => offsets(height - total(&rows, row_gap), rows.len(), align_content),
            None => vec![0; rows.len()],
        };
        let column_starts = starts(&columns, column_gap, &column_spaces);
        let row_starts = starts(&rows, row_gap, &row_spaces);

        for item in &items {
            let width = area(&columns, item.column, item.column_span, column_gap);
            let height = area(&rows, item.row, item.row_span, row_gap);

            let style = item.unit.style(tree);
            let extra = style.extra();
            let justify = extra.justify_self.unwrap_or(justify_items);
            let align = extra.align_self.unwrap_or(align_items);

            let stretch_x = stretches_x(tree, item, justify_items);
            let stretch_y = align == Align::Stretch && style.height == Length::Auto;
            let inset = inset(&columns, &exact_columns, item, column_gap);

            let outer = item.unit.measure(
                tree,
                Constraints {
                    width: if stretch_x { width } else { width - inset },
                    height: Some(height),
                    exact_width: stretch_x.then_some(width),
                    exact_height: stretch_y.then_some(height),
                    intrinsic: !stretch_x,
                    fit: !stretch_x,
                    ignore_own_width: false,
                    whole_words: false,
                    shares_as_auto: space.shares_as_auto,
                    wrap_inset: if stretch_x { inset } else { 0 },
                },
            );

            let inside = |align: Align, free: i32| match align {
                Align::Start | Align::Stretch => 0,
                Align::End => free.max(0),
                Align::Center => free.max(0) / 2,
            };

            item.unit.place(
                tree,
                column_starts[item.column] + inside(justify, width - outer.width),
                row_starts[item.row] + inside(align, height - outer.height),
            );
        }

        Size {
            width: total(&columns, column_gap) + column_spaces.iter().sum::<i32>(),
            height: total(&rows, row_gap) + row_spaces.iter().sum::<i32>(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::super::testing::*;
    use crate::engine::style::{Align, Direction, Display, Distribute, Length, Track};
    use crate::engine::tree::{Index, Tree};

    fn cell(tree: &mut Tree, id: u32, value: &str) -> Index {
        let label = text(tree, id + 100, value);
        element(tree, id, Display::Block, &[label])
    }

    fn grid(tree: &mut Tree, columns: Vec<Track>, children: &[Index]) -> Index {
        let root = element(tree, 99, Display::Grid, children);
        tree.node_mut(root).style.extra_mut().columns = columns;
        root
    }

    fn rect(tree: &Tree, index: Index) -> (i32, i32, i32, i32) {
        let geometry = &tree.node(index).geometry;
        (
            geometry.x,
            geometry.y,
            geometry.outer.width,
            geometry.outer.height,
        )
    }

    #[test]
    fn auto_tracks_stretch_only_when_justify_is_unset() {
        let mut tree = Tree::default();
        let (a, b) = (cell(&mut tree, 1, "a"), cell(&mut tree, 2, "bc"));
        let root = grid(&mut tree, vec![Track::Auto, Track::Auto], &[a, b]);
        measure(&mut tree, root, 30);
        assert_eq!(rect(&tree, b).2 + rect(&tree, a).2, 30);

        tree.node_mut(root).style.extra_mut().justify = Distribute::Start;
        tree.mark_dirty(root);
        measure(&mut tree, root, 30);
        assert_eq!(rect(&tree, a), (0, 0, 1, 1));
        assert_eq!(rect(&tree, b), (1, 0, 2, 1));
    }

    #[test]
    fn justify_spreads_what_the_tracks_leave() {
        let mut tree = Tree::default();
        let (a, b) = (cell(&mut tree, 1, "a"), cell(&mut tree, 2, "b"));
        let root = grid(&mut tree, vec![Track::Cells(4), Track::Cells(6)], &[a, b]);
        tree.node_mut(root).style.extra_mut().justify = Distribute::Center;

        measure(&mut tree, root, 30);

        assert_eq!(rect(&tree, a), (10, 0, 4, 1));
        assert_eq!(rect(&tree, b), (14, 0, 6, 1));
    }

    #[test]
    fn text_wraps_in_a_fraction_share_not_its_whole_cells() {
        let mut tree = Tree::default();
        let a = cell(&mut tree, 1, "x");
        let b = cell(&mut tree, 2, "abc def");
        // Two tracks share 13 cells: 6.5 each, so text wraps at 6.
        let root = grid(&mut tree, vec![Track::Fr(1.0), Track::Fr(1.0)], &[a, b]);

        measure(&mut tree, root, 13);

        assert_eq!(rect(&tree, b).3, 2);
    }

    #[test]
    fn a_scrolling_item_with_a_width_keeps_it_as_its_minimum() {
        let mut tree = Tree::default();
        let (a, b) = (cell(&mut tree, 1, ""), cell(&mut tree, 2, ""));
        let style = &mut tree.node_mut(a).style;
        style.width = Length::Cells(8);
        style.extra_mut().scrolls = true;
        let root = grid(&mut tree, vec![Track::Fr(1.0), Track::Fr(1.0)], &[a, b]);

        measure(&mut tree, root, 10);

        assert_eq!(rect(&tree, b), (8, 0, 2, 1));
    }

    #[test]
    fn fixed_tracks_hold_their_size() {
        let mut tree = Tree::default();
        let (a, b) = (cell(&mut tree, 1, "a"), cell(&mut tree, 2, "b"));
        let root = grid(&mut tree, vec![Track::Cells(4), Track::Cells(6)], &[a, b]);

        measure(&mut tree, root, 30);

        assert_eq!(rect(&tree, a), (0, 0, 4, 1));
        assert_eq!(rect(&tree, b), (4, 0, 6, 1));
    }

    #[test]
    fn fractions_share_what_is_left() {
        let mut tree = Tree::default();
        let items: Vec<_> = (1..=3).map(|id| cell(&mut tree, id, "x")).collect();
        let columns = vec![Track::Cells(4), Track::Fr(1.0), Track::Fr(2.0)];
        let root = grid(&mut tree, columns, &items);

        measure(&mut tree, root, 34);

        assert_eq!(rect(&tree, items[1]), (4, 0, 10, 1));
        assert_eq!(rect(&tree, items[2]), (14, 0, 20, 1));
    }

    #[test]
    fn auto_tracks_fit_their_widest_item() {
        let mut tree = Tree::default();
        let (a, b) = (cell(&mut tree, 1, "aaaa"), cell(&mut tree, 2, "b"));
        let (c, d) = (cell(&mut tree, 3, "cc"), cell(&mut tree, 4, "d"));
        let columns = vec![Track::Auto, Track::Fr(1.0)];
        let root = grid(&mut tree, columns, &[a, b, c, d]);

        measure(&mut tree, root, 20);

        assert_eq!(rect(&tree, c), (0, 1, 4, 1));
        assert_eq!(rect(&tree, d), (4, 1, 16, 1));
    }

    #[test]
    fn spare_room_goes_to_auto_tracks_without_fractions() {
        let mut tree = Tree::default();
        let (a, b) = (cell(&mut tree, 1, "a"), cell(&mut tree, 2, "b"));
        let root = grid(&mut tree, vec![Track::Auto, Track::Auto], &[a, b]);

        measure(&mut tree, root, 20);

        assert_eq!(rect(&tree, b).2, 10);
    }

    #[test]
    fn items_wrap_into_implicit_rows() {
        let mut tree = Tree::default();
        let items: Vec<_> = (1..=5).map(|id| cell(&mut tree, id, "x")).collect();
        let root = grid(&mut tree, vec![Track::Fr(1.0), Track::Fr(1.0)], &items);

        assert_eq!(measure(&mut tree, root, 10).height, 3);
        assert_eq!(rect(&tree, items[4]), (0, 2, 5, 1));
    }

    #[test]
    fn gaps_separate_tracks() {
        let mut tree = Tree::default();
        let items: Vec<_> = (1..=4).map(|id| cell(&mut tree, id, "x")).collect();
        let root = grid(&mut tree, vec![Track::Fr(1.0), Track::Fr(1.0)], &items);
        let extra = tree.node_mut(root).style.extra_mut();
        extra.column_gap = 2;
        extra.row_gap = 1;

        assert_eq!(measure(&mut tree, root, 12).height, 3);
        assert_eq!(rect(&tree, items[3]), (7, 2, 5, 1));
    }

    #[test]
    fn explicit_placement_and_spans() {
        let mut tree = Tree::default();
        let (a, b) = (cell(&mut tree, 1, "a"), cell(&mut tree, 2, "b"));
        let extra = tree.node_mut(a).style.extra_mut();
        extra.column = Some(2);
        extra.row = Some(2);
        extra.column_span = 2;
        let columns = vec![Track::Cells(3), Track::Cells(3), Track::Cells(3)];
        let root = grid(&mut tree, columns, &[a, b]);

        measure(&mut tree, root, 20);

        assert_eq!(rect(&tree, a), (3, 1, 6, 1));
        assert_eq!(rect(&tree, b), (0, 0, 3, 1));
    }

    #[test]
    fn auto_placement_skips_taken_cells() {
        let mut tree = Tree::default();
        let (a, b, c) = (
            cell(&mut tree, 1, "a"),
            cell(&mut tree, 2, "b"),
            cell(&mut tree, 3, "c"),
        );
        let extra = tree.node_mut(a).style.extra_mut();
        extra.column = Some(1);
        extra.row = Some(1);
        let root = grid(
            &mut tree,
            vec![Track::Cells(2), Track::Cells(2)],
            &[b, c, a],
        );

        measure(&mut tree, root, 20);

        assert_eq!(rect(&tree, b), (2, 0, 2, 1));
        assert_eq!(rect(&tree, c), (0, 1, 2, 1));
    }

    #[test]
    fn spans_grow_auto_tracks_only_as_needed() {
        let mut tree = Tree::default();
        let wide = cell(&mut tree, 1, "aaaaaaaaaa");
        tree.node_mut(wide).style.extra_mut().column_span = 2;
        let root = grid(&mut tree, vec![Track::Auto, Track::Auto], &[wide]);
        tree.node_mut(root).style.width = Length::Fit;

        measure(&mut tree, root, 40);

        assert_eq!(rect(&tree, wide).2, 10);
    }

    #[test]
    fn column_flow_fills_columns_first() {
        let mut tree = Tree::default();
        let items: Vec<_> = (1..=3).map(|id| cell(&mut tree, id, "x")).collect();
        let root = grid(&mut tree, vec![Track::Cells(2), Track::Cells(2)], &items);
        let extra = tree.node_mut(root).style.extra_mut();
        extra.rows = vec![Track::Cells(1), Track::Cells(1)];
        extra.auto_flow = Direction::Column;

        measure(&mut tree, root, 20);

        assert_eq!(rect(&tree, items[1]), (0, 1, 2, 1));
        assert_eq!(rect(&tree, items[2]), (2, 0, 2, 1));
    }

    #[test]
    fn row_fractions_need_a_height() {
        let mut tree = Tree::default();
        let (a, b) = (cell(&mut tree, 1, "a"), cell(&mut tree, 2, "b"));
        let root = grid(&mut tree, vec![Track::Fr(1.0)], &[a, b]);
        let style = &mut tree.node_mut(root).style;
        style.height = Length::Cells(10);
        style.extra_mut().rows = vec![Track::Fr(1.0), Track::Fr(4.0)];

        measure(&mut tree, root, 10);

        assert_eq!(rect(&tree, b), (0, 2, 10, 8));
    }

    #[test]
    fn items_align_inside_their_area() {
        let mut tree = Tree::default();
        let a = cell(&mut tree, 1, "x");
        let extra = tree.node_mut(a).style.extra_mut();
        extra.justify_self = Some(Align::End);
        extra.align_self = Some(Align::Center);
        let root = grid(&mut tree, vec![Track::Cells(10)], &[a]);
        let extra = tree.node_mut(root).style.extra_mut();
        extra.rows = vec![Track::Cells(5)];

        measure(&mut tree, root, 20);

        assert_eq!(rect(&tree, a), (9, 2, 1, 1));
    }

    #[test]
    fn columns_count_wrapped_rows_inside_a_grid() {
        let mut tree = Tree::default();
        let a = cell(&mut tree, 1, "aaaa bbbb");
        let inner = grid(&mut tree, vec![Track::Fr(1.0)], &[a]);
        let label = text(&mut tree, 2, "end");
        let after = element(&mut tree, 3, Display::Block, &[label]);
        let root = element(&mut tree, 4, Display::Flex, &[inner, after]);
        tree.node_mut(root).style.extra_mut().direction = Direction::Column;

        assert_eq!(measure(&mut tree, root, 5).height, 3);
    }

    #[test]
    fn an_empty_grid_has_no_rows() {
        let mut tree = Tree::default();
        let root = grid(&mut tree, vec![Track::Fr(1.0)], &[]);

        assert_eq!(measure(&mut tree, root, 10).height, 0);
    }
}
