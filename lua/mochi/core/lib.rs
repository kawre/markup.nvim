//! Native core of mochi.nvim.
//!
//! Lua owns reactivity and everything that talks to Neovim. This crate owns the
//! retained node tree and turns it into line patches:
//!
//! ```text
//! commands -> tree -> layout -> paint -> diff -> patches
//! ```
//!
//! Only `engine::protocol` and `engine::lua` know about Lua. No Lua handle is
//! stored between calls, so the tree is plain data and mlua's limit of roughly
//! 8000 live handles under LuaJIT cannot be reached.

pub mod engine;
pub mod matcher;

// Neovim provides the Lua symbols at runtime, only test binaries need them linked.
#[cfg(test)]
#[link(name = "luajit-5.1")]
unsafe extern "C" {}

use mlua::prelude::*;
use unicode_segmentation::UnicodeSegmentation;

fn grapheme_ends(_: &Lua, text: LuaString) -> LuaResult<Option<Vec<usize>>> {
    Ok(text.to_str().ok().map(|text| {
        text.grapheme_indices(true)
            .map(|(start, grapheme)| start + grapheme.len())
            .collect()
    }))
}

// NOTE: skip_memory_check greatly improves performance
// https://github.com/mlua-rs/mlua/issues/318
#[mlua::lua_module(skip_memory_check)]
fn mochi_core(lua: &Lua) -> LuaResult<LuaTable> {
    let exports = lua.create_table()?;
    // The version this engine was built as, to tell whether it is the one the
    // Lua side expects.
    exports.set("version", env!("CARGO_PKG_VERSION"))?;
    exports.set(
        "create_engine",
        lua.create_function(engine::lua::create_engine)?,
    )?;
    exports.set(
        "create_matcher",
        lua.create_function(matcher::create_matcher)?,
    )?;
    exports.set("grapheme_ends", lua.create_function(grapheme_ends)?)?;
    Ok(exports)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn returns_byte_offsets_for_extended_graphemes() {
        let lua = Lua::new();
        let ends = lua.create_function(grapheme_ends).unwrap();
        let offsets = ends.call::<Vec<usize>>("a🇺🇸e\u{301}").unwrap();
        assert_eq!(offsets, [1, 9, 12]);
        let invalid = lua.create_string([0xff]).unwrap();
        assert_eq!(ends.call::<Option<Vec<usize>>>(invalid).unwrap(), None);
    }

    #[test]
    fn module_exports_the_version_and_constructors() {
        let lua = Lua::new();
        let exports = mochi_core(&lua).unwrap();
        assert_eq!(
            exports.get::<String>("version").unwrap(),
            env!("CARGO_PKG_VERSION")
        );
        for name in ["create_engine", "create_matcher", "grapheme_ends"] {
            assert!(exports.get::<mlua::Function>(name).is_ok(), "{name}");
        }
    }
}
