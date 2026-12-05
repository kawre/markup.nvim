//! Flexbox, with integer cells instead of fractional pixels.

use super::anonymous::{self, Unit};
use super::{Constraints, Space, Strategy, share};
use crate::engine::style::{Align, Direction, Distribute, Length};
use crate::engine::tree::{Index, Size, Tree};
use std::ops::Range;

pub struct Flex;

struct Item {
    unit: Unit,
    base: i32,
    /// Margin, border and padding along the main axis, which never shrink.
    edges: i32,
    min: i32,
    /// Set while `min` is the automatic one and not measured yet: it only
    /// matters once the line has to shrink. Holds the item's own width.
    pending_min: Option<Option<i32>>,
    max: i32,
    grow: f32,
    shrink: f32,
    main: i32,
    /// Whole cells available to wrap anonymous text before its edges are snapped.
    text_main: i32,
    cross: i32,
    align: Align,
    /// Whether the item may take its line's cross size.
    stretches: bool,
}

struct Line {
    items: Range<usize>,
    cross: i32,
}

/// Axis dependent reads, so the algorithm itself only speaks main and cross.
#[derive(Clone, Copy)]
struct Axis {
    column: bool,
}

impl Item {
    fn measured_main(&self, axis: Axis) -> i32 {
        if !axis.column && matches!(self.unit, Unit::Texts(_)) {
            self.text_main
        } else {
            self.main
        }
    }
}

impl Axis {
    fn main(self, size: Size) -> i32 {
        if self.column { size.height } else { size.width }
    }

    fn cross(self, size: Size) -> i32 {
        if self.column { size.width } else { size.height }
    }

    fn size(self, main: i32, cross: i32) -> Size {
        if self.column {
            Size {
                width: cross,
                height: main,
            }
        } else {
            Size {
                width: main,
                height: cross,
            }
        }
    }

    /// Asks for an item's natural size.
    fn natural(self, space: Space) -> Constraints {
        if self.column {
            // Height depends on wrapping, which depends on the width here.
            Constraints {
                height: space.height,
                shares_as_auto: space.shares_as_auto,
                ..Constraints::fit_content(space.width)
            }
        } else {
            Constraints {
                shares_as_auto: space.shares_as_auto,
                ..Constraints::intrinsic(space.width)
            }
        }
    }

    /// Lays an item out at its final main size, and cross size when given.
    fn exact(self, space: Space, main: i32, cross: Option<i32>) -> Constraints {
        if self.column {
            Constraints {
                width: space.width,
                height: Some(main),
                exact_width: cross,
                exact_height: Some(main),
                intrinsic: cross.is_none(),
                fit: cross.is_none(),
                ignore_own_width: false,
                whole_words: false,
                shares_as_auto: space.shares_as_auto,
                wrap_inset: 0,
            }
        } else {
            Constraints {
                width: main,
                height: cross.or(space.height),
                exact_width: Some(main),
                exact_height: cross,
                intrinsic: false,
                fit: false,
                ignore_own_width: false,
                whole_words: false,
                shares_as_auto: space.shares_as_auto,
                wrap_inset: 0,
            }
        }
    }
}

fn collect_items(
    tree: &mut Tree,
    node: Index,
    space: Space,
    axis: Axis,
    align: Align,
) -> Vec<Item> {
    let mut ordered: Vec<(i32, Unit)> = anonymous::items(tree, node)
        .into_iter()
        .map(|unit| (unit.style(tree).extra().order, unit))
        .collect();
    ordered.sort_by_key(|(order, _)| *order);

    let reference = if axis.column {
        space.height.unwrap_or(0)
    } else {
        space.width
    };

    ordered
        .into_iter()
        .map(|(_, unit)| {
            let style = unit.style(tree);
            let extra = style.extra();
            // As CSS: a column item that stretches has the container's width
            // before its height is known, so its text wraps at that width.
            let stretched = axis.column
                && !space.intrinsic
                && extra.align_self.unwrap_or(align) == Align::Stretch
                && style.width == Length::Auto;
            let natural = if stretched {
                let constraints = Constraints {
                    exact_width: Some(space.width),
                    intrinsic: false,
                    fit: false,
                    ..axis.natural(space)
                };
                unit.size(tree, constraints)
            } else {
                unit.size(tree, axis.natural(space))
            };

            let style = unit.style(tree);
            let extra = style.extra();
            let edges = if axis.column {
                style.margin.vertical() + style.inner().vertical()
            } else {
                style.margin.horizontal() + style.inner().horizontal()
            };

            let (min, max) = if axis.column {
                (extra.min_height, extra.max_height)
            } else {
                (extra.min_width, extra.max_width)
            };
            let min = min.resolve(reference).map(|min| min + edges);
            let max = max.resolve(reference).map_or(i32::MAX, |max| max + edges);

            let base = match extra.basis {
                Length::Auto => axis.main(natural),
                basis => basis.resolve(reference).unwrap_or(axis.main(natural)),
            };

            let cross_length = if axis.column {
                style.width
            } else {
                style.height
            };
            let item_align = extra.align_self.unwrap_or(align);
            let (grow, shrink) = (extra.grow, extra.shrink);
            // As CSS: a scroll container, cut off with `hidden`, may shrink
            // past its content; one cut off with `clip` alone may not. What
            // the container itself needs at its narrowest still counts the
            // content, so that measure keeps it.
            let clips = extra.scrolls && !space.whole_words;
            let specified = match style.width {
                Length::Full | Length::Fraction(_) if space.shares_as_auto => None,
                width => width.resolve(reference).map(|width| width + edges),
            };

            // Like CSS `min-width: auto` and `min-height: auto`. Text cannot
            // reflow vertically, so a column item keeps its rows. A row item
            // may wrap, but not below its longest word: past that, its text
            // would run out of it. What clips its overflow may shrink freely.
            //
            // Its natural size is never below it, so it changes nothing until
            // the line has to shrink, and is only measured then. Unless the
            // size may already be below it: a `basis`, a `max_width`, or a
            // natural size that reached what the line has, as a word too
            // long for it would.
            let auto_basis = extra.basis == Length::Auto;
            let mut pending_min = None;
            let min = min.unwrap_or_else(|| {
                if axis.column {
                    axis.main(natural)
                } else if clips {
                    0
                } else if auto_basis && max == i32::MAX && base < reference {
                    pending_min = Some(specified);
                    0
                } else {
                    narrowest(tree, &unit, space, specified)
                }
            });

            Item {
                unit,
                base,
                edges,
                min,
                pending_min,
                max,
                grow,
                shrink,
                main: base.clamp(min, max.max(min)),
                text_main: base.clamp(min, max.max(min)),
                cross: 0,
                align: item_align,
                stretches: item_align == Align::Stretch && cross_length == Length::Auto,
            }
        })
        .collect()
}

/// The automatic minimum of a row item: what its content needs at its
/// narrowest, but no more than its own width.
fn narrowest(tree: &mut Tree, unit: &Unit, space: Space, specified: Option<i32>) -> i32 {
    // A share of the container, such as `width = "full"`, is `auto` here, as
    // in CSS.
    let constraints = Constraints {
        ignore_own_width: !space.whole_words,
        shares_as_auto: true,
        ..Constraints::min_content()
    };
    let narrowest = unit.size(tree, constraints).width;
    specified.map_or(narrowest, |specified| narrowest.min(specified))
}

/// Measures the minimums left for when a line has to shrink. They are no
/// more than the base sizes, so the sizes found so far stay as they are.
fn settle_mins(tree: &mut Tree, items: &mut [Item], space: Space) {
    for item in items {
        if let Some(specified) = item.pending_min.take() {
            item.min = narrowest(tree, &item.unit, space, specified);
        }
    }
}

fn break_lines(items: &[Item], limit: Option<i32>, gap: i32) -> Vec<Line> {
    let mut lines = Vec::new();
    let mut start = 0;
    let mut used = 0;

    for (position, item) in items.iter().enumerate() {
        let needed = item.main + if position > start { gap } else { 0 };
        if limit.is_some_and(|limit| position > start && used + needed > limit) {
            lines.push(Line {
                items: start..position,
                cross: 0,
            });
            start = position;
            used = item.main;
        } else {
            used += needed;
        }
    }

    if start < items.len() {
        lines.push(Line {
            items: start..items.len(),
            cross: 0,
        });
    }
    lines
}

/// Grows or shrinks a line to fill `available`. An item that hits a limit is
/// frozen at it, and the rest is shared again among the others.
fn resolve_flexible(items: &mut [Item], available: i32) {
    let natural: i32 = items.iter().map(|item| item.base).sum();
    let growing = natural < available;
    let mut frozen = vec![false; items.len()];

    loop {
        let weights: Vec<f32> = items
            .iter()
            .enumerate()
            .map(|(position, item)| {
                if frozen[position] {
                    0.0
                } else if growing {
                    item.grow
                } else {
                    // As in CSS, by the item's own size: its margin does not shrink.
                    item.shrink * (item.base - item.edges).max(0) as f32
                }
            })
            .collect();

        let total_weight: f64 = weights.iter().map(|&w| f64::from(w)).sum();
        if total_weight <= 0.0 {
            return;
        }

        let taken: i32 = items
            .iter()
            .enumerate()
            .map(|(position, item)| {
                if frozen[position] {
                    item.main
                } else {
                    item.base
                }
            })
            .sum();

        let shares = share(available - taken, &weights);

        let mut clamped = false;
        for (position, item) in items.iter_mut().enumerate() {
            if frozen[position] {
                continue;
            }
            let target = item.base + shares[position];
            let limited = target.clamp(item.min, item.max.max(item.min));
            item.main = limited;
            let portion =
                f64::from(available - taken) * f64::from(weights[position]) / total_weight;
            item.text_main =
                (item.base + portion.floor() as i32).clamp(item.min, item.max.max(item.min));
            if limited != target {
                frozen[position] = true;
                clamped = true;
            }
        }

        if !clamped {
            return;
        }
    }
}

/// Space before each of `count` items, given `free` spare cells.
pub(super) fn offsets(free: i32, count: usize, mode: Distribute) -> Vec<i32> {
    let mut result = vec![0; count];
    if count == 0 || free <= 0 {
        return result;
    }

    let n = count as f64;
    let free_f = free as f64;
    let start = |position: usize| -> i32 {
        let i = position as f64;
        let value = match mode {
            Distribute::Normal | Distribute::Start | Distribute::Stretch => 0.0,
            Distribute::End => free_f,
            Distribute::Center => (free_f / 2.0).floor(),
            Distribute::Between if count == 1 => 0.0,
            Distribute::Between => free_f * i / (n - 1.0),
            Distribute::Around => free_f * (2.0 * i + 1.0) / (2.0 * n),
            Distribute::Evenly => free_f * (i + 1.0) / (n + 1.0),
        };
        value.floor() as i32
    };

    let mut previous = 0;
    for (position, slot) in result.iter_mut().enumerate() {
        let current = start(position);
        *slot = current - previous;
        previous = current;
    }
    result
}

impl Strategy for Flex {
    fn arrange(&self, tree: &mut Tree, node: Index, space: Space) -> Size {
        let style = &tree.node(node).style;
        let extra = style.extra();
        let axis = Axis {
            column: extra.direction == Direction::Column,
        };
        let reverse = style.reverse;
        let wrap = extra.wrap;
        let (justify, align, align_content) = (extra.justify, extra.align, extra.align_content);
        let (min_cross, max_cross) = if axis.column {
            (extra.min_width, extra.max_width)
        } else {
            (extra.min_height, extra.max_height)
        };

        let (row_gap, column_gap) = (
            extra.row_gap.max(style.spacing),
            extra.column_gap.max(style.spacing),
        );
        let (main_gap, cross_gap) = if axis.column {
            (row_gap, column_gap)
        } else {
            (column_gap, row_gap)
        };

        let definite_main = if axis.column {
            space.height
        } else {
            (!space.intrinsic).then_some(space.width)
        };
        let definite_cross = if axis.column {
            (!space.intrinsic).then_some(space.width)
        } else {
            space.height
        };

        // `fit` keeps a row at its natural size, unless that does not fit.
        let fit_limit = (!axis.column && space.intrinsic && space.fit).then_some(space.width);

        let mut items = collect_items(tree, node, space, axis, align);
        let limit = definite_main.or(fit_limit).filter(|_| wrap);
        let mut lines = break_lines(&items, limit, main_gap);

        // Main sizes, line by line.
        for line in &lines {
            let line_items = &mut items[line.items.clone()];
            let gaps = main_gap * (line_items.len() as i32 - 1);

            let natural: i32 = line_items.iter().map(|item| item.base).sum();
            if let Some(main) = definite_main {
                if natural + gaps > main {
                    settle_mins(tree, line_items, space);
                }
                resolve_flexible(line_items, main - gaps);
            } else if let Some(limit) = fit_limit
                && natural + gaps > limit
            {
                settle_mins(tree, line_items, space);
                resolve_flexible(line_items, limit - gaps);
            }
        }

        // Cross sizes follow from the main size each item ended up with.
        for line in &mut lines {
            for item in &mut items[line.items.clone()] {
                let outer = item
                    .unit
                    .size(tree, axis.exact(space, item.measured_main(axis), None));
                item.cross = axis.cross(outer);
                line.cross = line.cross.max(item.cross);
            }
        }

        let count = lines.len() as i32;
        let cross_gaps = cross_gap * (count - 1).max(0);
        let natural_cross: i32 = lines.iter().map(|line| line.cross).sum::<i32>() + cross_gaps;

        // A single line takes the whole container, several share what is left.
        // As CSS: a single line is no taller than the container may be, so
        // what stretches does not reach past it.
        if lines.len() == 1 && !wrap && definite_cross.is_none() {
            let reference = if axis.column {
                space.width
            } else {
                space.height.unwrap_or(0)
            };
            let cross = lines[0].cross;
            let cross = max_cross
                .resolve(reference)
                .map_or(cross, |max| cross.min(max));
            lines[0].cross = min_cross
                .resolve(reference)
                .map_or(cross, |min| cross.max(min));
        }

        let mut line_offsets = vec![0; lines.len()];
        if let Some(cross) = definite_cross {
            let free = cross - natural_cross;
            if lines.len() == 1 && !wrap {
                lines[0].cross = cross;
            } else if free > 0 {
                if matches!(align_content, Distribute::Normal | Distribute::Stretch) {
                    let shares = share(free, &vec![1.0; lines.len()]);
                    for (line, extra_cross) in lines.iter_mut().zip(shares) {
                        line.cross += extra_cross;
                    }
                } else {
                    line_offsets = offsets(free, lines.len(), align_content);
                }
            }
        }

        let mut baseline = None;
        let mut main_used = 0;
        let mut cross_position = 0;

        for (number, line) in lines.iter().enumerate() {
            cross_position += line_offsets[number];

            let line_items = &items[line.items.clone()];
            let used: i32 = line_items.iter().map(|item| item.main).sum::<i32>()
                + main_gap * (line_items.len() as i32 - 1);
            main_used = main_used.max(used);

            let line_main = definite_main.unwrap_or(used);
            let spaces = offsets(line_main - used, line_items.len(), justify);

            let mut main_position = 0;
            for (position, item) in line_items.iter().enumerate() {
                main_position += spaces[position];

                let stretch = item.stretches.then_some(line.cross);
                let item_space = if axis.column {
                    Space {
                        width: line.cross,
                        ..space
                    }
                } else {
                    space
                };
                let outer = item.unit.measure(
                    tree,
                    axis.exact(item_space, item.measured_main(axis), stretch),
                );

                let free_cross = line.cross - axis.cross(outer);
                let inside = match item.align {
                    Align::Start | Align::Stretch => 0,
                    // Like CSS `safe`: a terminal has no column before the first.
                    Align::End => free_cross.max(0),
                    Align::Center => free_cross.max(0) / 2,
                };

                let main_at = if reverse {
                    line_main - main_position - item.main
                } else {
                    main_position
                };

                let at = axis.size(main_at, cross_position + inside);
                item.unit.place(tree, at.width, at.height);
                if axis.column || position == 0 {
                    baseline = Some(at.height + item.unit.baseline(tree, outer.height));
                }

                main_position += item.main + main_gap;
            }

            cross_position += line.cross + cross_gap;
        }

        tree.node_mut(node).geometry.baseline = baseline;
        let cross_used = (cross_position - cross_gap).max(0);
        axis.size(main_used, cross_used)
    }
}

#[cfg(test)]
mod tests {
    use super::super::testing::*;
    use super::offsets;
    use crate::engine::style::{
        Align, Direction, Display, Distribute, Length, Overflow, WhiteSpace,
    };
    use crate::engine::tree::{Index, Size, Tree};

    fn item(tree: &mut Tree, id: u32, value: &str) -> Index {
        let label = text(tree, id + 100, value);
        element(tree, id, Display::Block, &[label])
    }

    fn row(tree: &mut Tree, children: &[Index]) -> Index {
        element(tree, 99, Display::Flex, children)
    }

    fn x(tree: &Tree, index: Index) -> i32 {
        tree.node(index).geometry.x
    }

    fn width(tree: &Tree, index: Index) -> i32 {
        tree.node(index).geometry.outer.width
    }

    #[test]
    fn items_sit_side_by_side_at_natural_width() {
        let mut tree = Tree::default();
        let (a, b) = (item(&mut tree, 1, "aa"), item(&mut tree, 2, "bbb"));
        let root = row(&mut tree, &[a, b]);

        assert_eq!(
            measure(&mut tree, root, 20),
            Size {
                width: 20,
                height: 1
            }
        );
        assert_eq!((x(&tree, a), width(&tree, a)), (0, 2));
        assert_eq!((x(&tree, b), width(&tree, b)), (2, 3));
    }

    #[test]
    fn grow_shares_free_space_by_ratio() {
        let mut tree = Tree::default();
        let (a, b) = (item(&mut tree, 1, "a"), item(&mut tree, 2, "b"));
        tree.node_mut(a).style.extra_mut().grow = 1.0;
        tree.node_mut(b).style.extra_mut().grow = 3.0;
        let root = row(&mut tree, &[a, b]);

        measure(&mut tree, root, 22);

        assert_eq!((width(&tree, a), width(&tree, b)), (6, 16));
    }

    #[test]
    fn grow_never_loses_a_cell_to_rounding() {
        let mut tree = Tree::default();
        let items: Vec<_> = (1..=3).map(|id| item(&mut tree, id, "x")).collect();
        for &index in &items {
            tree.node_mut(index).style.extra_mut().grow = 1.0;
        }
        let root = row(&mut tree, &items);

        measure(&mut tree, root, 10);

        let total: i32 = items.iter().map(|&index| width(&tree, index)).sum();
        assert_eq!(total, 10);
    }

    #[test]
    fn max_size_freezes_an_item_and_the_rest_take_over() {
        let mut tree = Tree::default();
        let (a, b) = (item(&mut tree, 1, "a"), item(&mut tree, 2, "b"));
        for index in [a, b] {
            tree.node_mut(index).style.extra_mut().grow = 1.0;
        }
        tree.node_mut(a).style.extra_mut().max_width = Length::Cells(3);
        let root = row(&mut tree, &[a, b]);

        measure(&mut tree, root, 20);

        assert_eq!((width(&tree, a), width(&tree, b)), (3, 17));
    }

    #[test]
    fn shrink_is_weighted_by_size() {
        let mut tree = Tree::default();
        let (a, b) = (
            item(&mut tree, 1, "aaaa aaaaa"),
            item(&mut tree, 2, "bbbb bbbb bbbb bbbbb"),
        );
        let root = row(&mut tree, &[a, b]);

        measure(&mut tree, root, 15);

        assert_eq!((width(&tree, a), width(&tree, b)), (5, 10));
    }

    #[test]
    fn shrink_zero_keeps_an_item_whole() {
        let mut tree = Tree::default();
        let (a, b) = (
            item(&mut tree, 1, "aaaaaaaaaa"),
            item(&mut tree, 2, "bb bb bb b"),
        );
        tree.node_mut(a).style.extra_mut().shrink = 0.0;
        let root = row(&mut tree, &[a, b]);

        measure(&mut tree, root, 12);

        assert_eq!((width(&tree, a), width(&tree, b)), (10, 2));
    }

    #[test]
    fn basis_replaces_the_natural_size() {
        let mut tree = Tree::default();
        let a = item(&mut tree, 1, "a");
        tree.node_mut(a).style.extra_mut().basis = Length::Cells(7);
        let root = row(&mut tree, &[a]);

        measure(&mut tree, root, 20);

        assert_eq!(width(&tree, a), 7);
    }

    #[test]
    fn justify_modes_place_free_space() {
        let cases = [
            (Distribute::Start, vec![0, 1, 2]),
            (Distribute::End, vec![7, 8, 9]),
            (Distribute::Center, vec![3, 4, 5]),
            (Distribute::Between, vec![0, 4, 9]),
            (Distribute::Around, vec![1, 4, 7]),
            (Distribute::Evenly, vec![1, 4, 7]),
        ];

        for (mode, expected) in cases {
            let mut tree = Tree::default();
            let items: Vec<_> = (1..=3).map(|id| item(&mut tree, id, "x")).collect();
            let root = row(&mut tree, &items);
            tree.node_mut(root).style.extra_mut().justify = mode;

            measure(&mut tree, root, 10);

            let positions: Vec<_> = items.iter().map(|&index| x(&tree, index)).collect();
            assert_eq!(positions, expected, "{mode:?}");
        }
    }

    #[test]
    fn offsets_never_spend_more_than_is_free() {
        for mode in [
            Distribute::Between,
            Distribute::Around,
            Distribute::Evenly,
            Distribute::End,
        ] {
            for free in 0..40 {
                for count in 1..7 {
                    let total: i32 = offsets(free, count, mode).iter().sum();
                    assert!(total <= free, "{mode:?} {free} {count}");
                }
            }
        }
    }

    #[test]
    fn align_places_items_on_the_cross_axis() {
        let cases = [(Align::Start, 0), (Align::Center, 2), (Align::End, 4)];

        for (align, expected) in cases {
            let mut tree = Tree::default();
            let a = item(&mut tree, 1, "x");
            let root = row(&mut tree, &[a]);
            let style = &mut tree.node_mut(root).style;
            style.height = Length::Cells(5);
            style.extra_mut().align = align;

            measure(&mut tree, root, 10);

            assert_eq!(tree.node(a).geometry.y, expected, "{align:?}");
        }
    }

    #[test]
    fn overflowing_items_stay_inside_the_first_column() {
        for align in [Align::Center, Align::End] {
            let mut tree = Tree::default();
            let a = item(&mut tree, 1, "x");
            tree.node_mut(a).style.width = Length::Cells(30);
            let root = row(&mut tree, &[a]);
            let extra = tree.node_mut(root).style.extra_mut();
            extra.direction = Direction::Column;
            extra.align = align;

            measure(&mut tree, root, 10);

            assert_eq!(tree.node(a).geometry.x, 0, "{align:?}");
        }
    }

    #[test]
    fn stretch_fills_the_cross_axis() {
        let mut tree = Tree::default();
        let a = item(&mut tree, 1, "x");
        let root = row(&mut tree, &[a]);
        tree.node_mut(root).style.height = Length::Cells(5);

        measure(&mut tree, root, 10);

        assert_eq!(tree.node(a).geometry.outer.height, 5);
    }

    #[test]
    fn stretch_leaves_explicit_sizes_alone() {
        let mut tree = Tree::default();
        let a = item(&mut tree, 1, "x");
        tree.node_mut(a).style.height = Length::Cells(2);
        let root = row(&mut tree, &[a]);
        tree.node_mut(root).style.height = Length::Cells(5);

        measure(&mut tree, root, 10);

        assert_eq!(tree.node(a).geometry.outer.height, 2);
    }

    #[test]
    fn align_self_overrides_the_container() {
        let mut tree = Tree::default();
        let (a, b) = (item(&mut tree, 1, "x"), item(&mut tree, 2, "y"));
        tree.node_mut(b).style.extra_mut().align_self = Some(Align::End);
        let root = row(&mut tree, &[a, b]);
        let style = &mut tree.node_mut(root).style;
        style.height = Length::Cells(5);
        style.extra_mut().align = Align::Start;

        measure(&mut tree, root, 10);

        assert_eq!((tree.node(a).geometry.y, tree.node(b).geometry.y), (0, 4));
    }

    #[test]
    fn wrap_moves_items_to_new_lines() {
        let mut tree = Tree::default();
        let items: Vec<_> = (1..=3).map(|id| item(&mut tree, id, "aaaa")).collect();
        let root = row(&mut tree, &items);
        tree.node_mut(root).style.extra_mut().wrap = true;

        assert_eq!(measure(&mut tree, root, 9).height, 2);
        assert_eq!(tree.node(items[1]).geometry.x, 4);
        assert_eq!(
            (
                tree.node(items[2]).geometry.x,
                tree.node(items[2]).geometry.y
            ),
            (0, 1)
        );
    }

    #[test]
    fn gaps_separate_items_and_lines() {
        let mut tree = Tree::default();
        let items: Vec<_> = (1..=3).map(|id| item(&mut tree, id, "aaaa")).collect();
        let root = row(&mut tree, &items);
        let extra = tree.node_mut(root).style.extra_mut();
        extra.wrap = true;
        extra.column_gap = 1;
        extra.row_gap = 2;

        assert_eq!(measure(&mut tree, root, 9).height, 4);
        assert_eq!(tree.node(items[1]).geometry.x, 5);
        assert_eq!(tree.node(items[2]).geometry.y, 3);
    }

    #[test]
    fn align_content_spreads_lines() {
        let mut tree = Tree::default();
        let items: Vec<_> = (1..=2).map(|id| item(&mut tree, id, "aaaa")).collect();
        let root = row(&mut tree, &items);
        let style = &mut tree.node_mut(root).style;
        style.height = Length::Cells(6);
        let extra = style.extra_mut();
        extra.wrap = true;
        extra.align = Align::Start;
        extra.align_content = Distribute::Between;

        measure(&mut tree, root, 5);

        assert_eq!(tree.node(items[1]).geometry.y, 5);
    }

    #[test]
    fn order_changes_position_not_tree_order() {
        let mut tree = Tree::default();
        let (a, b) = (item(&mut tree, 1, "a"), item(&mut tree, 2, "b"));
        tree.node_mut(a).style.extra_mut().order = 1;
        let root = row(&mut tree, &[a, b]);

        measure(&mut tree, root, 10);

        assert_eq!((x(&tree, b), x(&tree, a)), (0, 1));
    }

    #[test]
    fn reverse_runs_from_the_far_end() {
        let mut tree = Tree::default();
        let (a, b) = (item(&mut tree, 1, "aa"), item(&mut tree, 2, "b"));
        let root = row(&mut tree, &[a, b]);
        tree.node_mut(root).style.reverse = true;

        measure(&mut tree, root, 10);

        assert_eq!((x(&tree, a), x(&tree, b)), (8, 7));
    }

    #[test]
    fn columns_stack_and_grow_vertically() {
        let mut tree = Tree::default();
        let (a, b) = (item(&mut tree, 1, "a"), item(&mut tree, 2, "b"));
        tree.node_mut(b).style.extra_mut().grow = 1.0;
        let root = row(&mut tree, &[a, b]);
        let style = &mut tree.node_mut(root).style;
        style.height = Length::Cells(8);
        style.extra_mut().direction = Direction::Column;

        measure(&mut tree, root, 10);

        assert_eq!(tree.node(b).geometry.y, 1);
        assert_eq!(tree.node(b).geometry.outer.height, 7);
        assert_eq!(width(&tree, a), 10);
    }

    #[test]
    fn columns_count_the_rows_of_wrapped_text() {
        let mut tree = Tree::default();
        let (a, b) = (
            item(&mut tree, 1, "aaaa bbbb cccc"),
            item(&mut tree, 2, "end"),
        );
        let root = row(&mut tree, &[a, b]);
        tree.node_mut(root).style.extra_mut().direction = Direction::Column;

        assert_eq!(measure(&mut tree, root, 5).height, 4);
        assert_eq!(tree.node(b).geometry.y, 3);
    }

    #[test]
    fn a_stretched_column_item_wraps_at_the_container_width() {
        let mut tree = Tree::default();
        let label = text(&mut tree, 1, "abcdefghij");
        let root = element(&mut tree, 2, Display::Flex, &[label]);
        tree.node_mut(root).style.extra_mut().direction = Direction::Column;

        // A word longer than the column breaks at its width.
        assert_eq!(measure(&mut tree, root, 6).height, 2);
    }

    #[test]
    fn columns_count_wrapped_rows_inside_nested_flex() {
        let mut tree = Tree::default();
        let marker = text(&mut tree, 1, "* ");
        let body = item(&mut tree, 2, "aaaa bbbb cccc");
        tree.node_mut(body).style.extra_mut().grow = 1.0;
        let list_item = element(&mut tree, 3, Display::Flex, &[marker, body]);
        let after = item(&mut tree, 4, "end");
        let root = row(&mut tree, &[list_item, after]);
        tree.node_mut(root).style.extra_mut().direction = Direction::Column;

        assert_eq!(measure(&mut tree, root, 7).height, 4);
        assert_eq!(tree.node(after).geometry.y, 3);
    }

    #[test]
    fn fit_only_shrinks_a_row_and_never_grows_it() {
        let mut tree = Tree::default();
        let a = item(&mut tree, 1, "aa");
        tree.node_mut(a).style.extra_mut().grow = 1.0;
        let inner = element(&mut tree, 2, Display::Flex, &[a]);
        tree.node_mut(inner).style.width = Length::Fit;
        let root = row(&mut tree, &[inner]);
        let extra = tree.node_mut(root).style.extra_mut();
        extra.direction = Direction::Column;
        extra.align = Align::Start;

        measure(&mut tree, root, 20);

        assert_eq!(width(&tree, a), 2);
    }

    #[test]
    fn centered_column_items_wrap_at_the_container() {
        let mut tree = Tree::default();
        let a = item(&mut tree, 1, "aaaa bbbb cccc");
        let root = row(&mut tree, &[a]);
        let extra = tree.node_mut(root).style.extra_mut();
        extra.direction = Direction::Column;
        extra.align = Align::Center;

        assert_eq!(measure(&mut tree, root, 5).height, 3);
        assert!(tree.node(a).geometry.outer.width <= 5);
    }

    #[test]
    fn column_items_do_not_shrink_below_their_content() {
        let mut tree = Tree::default();
        let (a, b) = (item(&mut tree, 1, "a"), item(&mut tree, 2, "b"));
        let root = row(&mut tree, &[a, b]);
        let style = &mut tree.node_mut(root).style;
        style.height = Length::Cells(1);
        style.extra_mut().direction = Direction::Column;

        measure(&mut tree, root, 10);

        assert_eq!(tree.node(a).geometry.outer.height, 1);
        assert_eq!(tree.node(b).geometry.y, 1);
    }

    #[test]
    fn column_height_comes_from_content_without_a_size() {
        let mut tree = Tree::default();
        let (a, b) = (item(&mut tree, 1, "a"), item(&mut tree, 2, "b"));
        let root = row(&mut tree, &[a, b]);
        tree.node_mut(root).style.extra_mut().direction = Direction::Column;

        assert_eq!(measure(&mut tree, root, 10).height, 2);
    }

    #[test]
    fn margins_count_towards_item_size() {
        let mut tree = Tree::default();
        let (a, b) = (item(&mut tree, 1, "a"), item(&mut tree, 2, "b"));
        tree.node_mut(a).style.margin.right = 3;
        let root = row(&mut tree, &[a, b]);

        measure(&mut tree, root, 20);

        assert_eq!(x(&tree, b), 4);
    }

    #[test]
    fn a_shrunk_inline_item_wraps_its_text_inside_itself() {
        let mut tree = Tree::default();
        let first = text(&mut tree, 1, "aaaa bbbb cccc");
        let inline = element(&mut tree, 2, Display::Inline, &[first]);
        let other = item(&mut tree, 3, "dddddddddd");
        let root = row(&mut tree, &[inline, other]);

        let size = measure(&mut tree, root, 20);

        // Both shrink to fit 20; the inline's text breaks inside its own box
        // rather than running past it.
        assert_eq!(width(&tree, inline) + width(&tree, other), 20);
        let text = tree.node(first);
        let fragments = text.fragments.as_ref().expect("the text wraps");
        assert!(
            fragments
                .iter()
                .all(|f| f.x + f.width <= width(&tree, inline))
        );
        assert!(size.height > 1);
    }

    #[test]
    fn a_margin_does_not_shrink_and_does_not_weigh_in() {
        let mut tree = Tree::default();
        let (a, b) = (
            item(&mut tree, 1, "aaaa aaaaa"),
            item(&mut tree, 2, "bbbb bbbbb"),
        );
        tree.node_mut(a).style.margin.left = 20;
        let root = row(&mut tree, &[a, b]);

        // 30 + 10 in 30: the 10 cells come off the two texts evenly, and the
        // margin stays whole.
        measure(&mut tree, root, 30);

        assert_eq!(width(&tree, a), 25);
        assert_eq!(width(&tree, b), 5);
        assert_eq!(x(&tree, b), 25);
    }

    #[test]
    fn an_item_that_cannot_wrap_does_not_shrink_below_its_text() {
        let mut tree = Tree::default();
        let (a, b) = (
            item(&mut tree, 1, "aaaaaaaaaa"),
            item(&mut tree, 2, "bb bb bb b"),
        );
        tree.node_mut(a).style.extra_mut().white_space = Some(WhiteSpace::Nowrap);
        let root = row(&mut tree, &[a, b]);

        measure(&mut tree, root, 14);

        assert_eq!(width(&tree, a), 10);
        assert_eq!(width(&tree, b), 4);
    }

    #[test]
    fn items_that_fit_are_not_measured_at_their_narrowest() {
        let mut tree = Tree::default();
        let (a, b) = (item(&mut tree, 1, "aaaa bbbb"), item(&mut tree, 2, "cc dd"));
        let root = row(&mut tree, &[a, b]);
        measure(&mut tree, root, 40);
        let fitting = tree.arranged;

        // The same row with less room has to shrink, and measures them.
        let mut other = Tree::default();
        let (a, b) = (
            item(&mut other, 1, "aaaa bbbb"),
            item(&mut other, 2, "cc dd"),
        );
        let root = row(&mut other, &[a, b]);
        measure(&mut other, root, 10);
        assert!(fitting < other.arranged, "{fitting} and {}", other.arranged);
        // Shrunk by their sizes, 9 to 5, and above their longest words.
        assert_eq!((width(&other, a), width(&other, b)), (6, 4));
    }

    #[test]
    fn a_basis_below_the_longest_word_still_keeps_it_whole() {
        let mut tree = Tree::default();
        let a = item(&mut tree, 1, "aaaaaa");
        tree.node_mut(a).style.extra_mut().basis = Length::Cells(2);
        let root = row(&mut tree, &[a]);

        // As CSS `min-width: auto`: the basis is below the word, which wins.
        measure(&mut tree, root, 20);
        assert_eq!(width(&tree, a), 6);
    }

    #[test]
    fn a_max_width_below_the_longest_word_caps_it() {
        let mut tree = Tree::default();
        let a = item(&mut tree, 1, "aaaaaa");
        tree.node_mut(a).style.extra_mut().max_width = Length::Cells(3);
        let root = row(&mut tree, &[a]);

        // As CSS: the automatic minimum is clamped by the maximum, so the
        // word runs past the item rather than widening it.
        measure(&mut tree, root, 20);
        assert_eq!(width(&tree, a), 3);
    }

    #[test]
    fn an_item_does_not_shrink_below_its_longest_word() {
        let mut tree = Tree::default();
        let (a, b) = (
            item(&mut tree, 1, "aaaaaaaa a"),
            item(&mut tree, 2, "bb bb bb b"),
        );
        let root = row(&mut tree, &[a, b]);

        // As CSS `min-width: auto`: "aaaaaaaa" stays whole, and `b` gives up
        // what `a` cannot.
        measure(&mut tree, root, 12);

        assert_eq!((width(&tree, a), width(&tree, b)), (8, 4));
    }

    #[test]
    fn a_word_longer_than_its_line_still_breaks_when_drawn() {
        let mut tree = Tree::default();
        let label = text(&mut tree, 1, "aaaaaaaaaa");
        let root = element(&mut tree, 2, Display::Block, &[label]);

        measure(&mut tree, root, 4);

        // Only the minimum keeps words whole; laid out, a long word breaks.
        let fragments = tree.node(label).fragments.as_ref().map(Vec::len);
        assert_eq!(fragments, Some(3));
    }

    #[test]
    fn an_item_that_clips_may_shrink_below_its_text() {
        let mut tree = Tree::default();
        let (a, b) = (
            item(&mut tree, 1, "aaaaaaaaaa"),
            item(&mut tree, 2, "bbbb bbbbb"),
        );
        let extra = tree.node_mut(a).style.extra_mut();
        extra.white_space = Some(WhiteSpace::Nowrap);
        extra.set_overflow(Some(Overflow::Hidden), None);
        let root = row(&mut tree, &[a, b]);

        measure(&mut tree, root, 14);

        assert_eq!(width(&tree, a), 7);
        assert_eq!(width(&tree, b), 7);
    }

    #[test]
    fn max_width_narrows_what_the_items_get() {
        let mut tree = Tree::default();
        let (a, b) = (
            item(&mut tree, 1, &["aaaa"; 6].join(" ")),
            item(&mut tree, 2, &["bbbb"; 6].join(" ")),
        );
        let root = row(&mut tree, &[a, b]);
        tree.node_mut(root).style.extra_mut().max_width = Length::Cells(40);

        let size = measure(&mut tree, root, 100);

        assert_eq!(size.width, 40);
        assert_eq!(width(&tree, a) + width(&tree, b), 40);
    }

    #[test]
    fn a_single_line_is_no_taller_than_max_height() {
        let mut tree = Tree::default();
        let short = item(&mut tree, 1, "a");
        let tall = item(&mut tree, 2, "b\nb\nb\nb");
        let root = row(&mut tree, &[short, tall]);
        tree.node_mut(root).style.extra_mut().max_height = Length::Cells(2);

        let size = measure(&mut tree, root, 20);

        // Both stretch to the line, which stops at the container. As in CSS,
        // the text that does not fit runs past its box.
        assert_eq!(size.height, 2);
        assert_eq!(tree.node(short).geometry.outer.height, 2);
        assert_eq!(tree.node(tall).geometry.outer.height, 2);
    }

    #[test]
    fn a_single_line_is_at_least_min_height() {
        let mut tree = Tree::default();
        let short = item(&mut tree, 1, "a");
        let root = row(&mut tree, &[short]);
        tree.node_mut(root).style.extra_mut().min_height = Length::Cells(3);

        measure(&mut tree, root, 20);

        assert_eq!(tree.node(short).geometry.outer.height, 3);
    }

    #[test]
    fn flex_nests_inside_flex() {
        let mut tree = Tree::default();
        let (a, b) = (item(&mut tree, 1, "a"), item(&mut tree, 2, "b"));
        let inner = element(&mut tree, 3, Display::Flex, &[a, b]);
        tree.node_mut(inner).style.extra_mut().grow = 1.0;
        let c = item(&mut tree, 4, "c");
        let root = row(&mut tree, &[inner, c]);

        measure(&mut tree, root, 20);

        assert_eq!(width(&tree, inner), 19);
        assert_eq!(x(&tree, c), 19);
    }

    #[test]
    fn an_empty_container_has_no_rows() {
        let mut tree = Tree::default();
        let root = row(&mut tree, &[]);

        assert_eq!(measure(&mut tree, root, 10).height, 0);
    }
}
