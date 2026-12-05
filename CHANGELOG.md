# Changelog

## [0.10.0](https://github.com/kawre/mochi.nvim/compare/v0.9.0...v0.10.0) (2026-12-05)


### ⚠ BREAKING CHANGES

* rename markup.nvim to mochi.nvim ([#68](https://github.com/kawre/mochi.nvim/issues/68))

### Features

* **devkit:** choose the browser that takes the screenshot PNG ([#76](https://github.com/kawre/mochi.nvim/issues/76)) ([909de72](https://github.com/kawre/mochi.nvim/commit/909de72c554b85fbb6173a0df01ac9df57415981))
* restore Mochi.list ([#71](https://github.com/kawre/mochi.nvim/issues/71)) ([5d1d169](https://github.com/kawre/mochi.nvim/commit/5d1d169b8b3315e4ecaccf3e8855edbd023b8125))
* **view:** snap by columns, and a skill that centers dashboards ([#77](https://github.com/kawre/mochi.nvim/issues/77)) ([3319a2d](https://github.com/kawre/mochi.nvim/commit/3319a2df0d72bdd7ecf0f408b269588eeeea0456))


### Bug Fixes

* **docs:** take inline-table param types from the source ([#75](https://github.com/kawre/mochi.nvim/issues/75)) ([929f8e0](https://github.com/kawre/mochi.nvim/commit/929f8e009d560971fa800056c5e571dd8b4fc5f0))
* **view:** a jump out of a column lands where it was aimed ([#78](https://github.com/kawre/mochi.nvim/issues/78)) ([1ec31bc](https://github.com/kawre/mochi.nvim/commit/1ec31bcda5d406b688a2d869b245e21c27e6e628))


### Code Refactoring

* rename markup.nvim to mochi.nvim ([#68](https://github.com/kawre/mochi.nvim/issues/68)) ([c48591f](https://github.com/kawre/mochi.nvim/commit/c48591fecfc3d1da49faf360d14e3d75f06cf1ef))

## [0.9.0](https://github.com/kawre/markup.nvim/compare/v0.8.0...v0.9.0) (2026-12-05)


### Features

* **input:** add native modal text inputs to views ([#59](https://github.com/kawre/markup.nvim/issues/59)) ([4bcc925](https://github.com/kawre/markup.nvim/commit/4bcc925fdb254bd2eb431e62c667e540813e37d1))
* one skill named markup-nvim for every agent, /markup-nvim:build in Claude Code ([#63](https://github.com/kawre/markup.nvim/issues/63)) ([27eaa74](https://github.com/kawre/markup.nvim/commit/27eaa740fc7f34711dc65deaac274133b778faba))
* **reactive:** make border, grid tracks and progress width reactive ([#58](https://github.com/kawre/markup.nvim/issues/58)) ([0cb2d17](https://github.com/kawre/markup.nvim/commit/0cb2d17a3b063ed76185db850a9fc734217c5405))


### Bug Fixes

* **types:** correct LuaLS annotations so every component completes its props ([#56](https://github.com/kawre/markup.nvim/issues/56)) ([2c602b8](https://github.com/kawre/markup.nvim/commit/2c602b89b1b87ae563e360843c59f215587aa202))

## [0.8.0](https://github.com/kawre/markup.nvim/compare/v0.7.1...v0.8.0) (2026-11-23)


### Features

* **canvas:** add 2D cell canvas element independent of layout ([#53](https://github.com/kawre/markup.nvim/issues/53)) ([f0a1370](https://github.com/kawre/markup.nvim/commit/f0a13703ba4e5ca41a8b5b2357c78bf0dbf69097))
* **playground:** run a playground file when it is saved ([#51](https://github.com/kawre/markup.nvim/issues/51)) ([e5b3046](https://github.com/kawre/markup.nvim/commit/e5b30466e4b7ee58a261048939983a0b99b82f41))

## [0.7.1](https://github.com/kawre/markup.nvim/compare/v0.7.0...v0.7.1) (2026-11-22)


### Bug Fixes

* **picker:** light every word of a match, and match what a row shows ([#50](https://github.com/kawre/markup.nvim/issues/50)) ([36b76b2](https://github.com/kawre/markup.nvim/commit/36b76b26dc75881cfb11939185bc3f3a830cc272))


### Performance Improvements

* highlights drawn only where Neovim draws, and engine frames that cost less ([#48](https://github.com/kawre/markup.nvim/issues/48)) ([11145a9](https://github.com/kawre/markup.nvim/commit/11145a92135c507ccfc7963a7a3427a04f48f408))

## [0.7.0](https://github.com/kawre/markup.nvim/compare/v0.6.0...v0.7.0) (2026-11-22)


### Features

* add text_overflow for clipped text ([9fd942f](https://github.com/kawre/markup.nvim/commit/9fd942f81bce3055007b82778198bd6633f539f6))


### Performance Improvements

* flex items that keep their layout, and keyed lists that move only what changed ([#47](https://github.com/kawre/markup.nvim/issues/47)) ([ab15148](https://github.com/kawre/markup.nvim/commit/ab15148840a2e9d91a9e718f72b703ed6ec7f34d))

## [0.6.0](https://github.com/kawre/markup.nvim/compare/v0.5.0...v0.6.0) (2026-11-22)


### Features

* a picker core for any look, that moves like a buffer and like Snacks ([#40](https://github.com/kawre/markup.nvim/issues/40)) ([71456e4](https://github.com/kawre/markup.nvim/commit/71456e4c552cc74e480caf27e326d77dd5a64c9f))
* add display overrides to elements ([#41](https://github.com/kawre/markup.nvim/issues/41)) ([1754e47](https://github.com/kawre/markup.nvim/commit/1754e47e0d486781de890a47d47ae730896ccfe9))


### Performance Improvements

* picker rows that stay, Rust matching off the main thread, and resizes that keep up ([#43](https://github.com/kawre/markup.nvim/issues/43)) ([7a74223](https://github.com/kawre/markup.nvim/commit/7a742238afab9c64bcc10ec3cff205b7002884a3))
* size flex and grid items without throwing out their layout ([#38](https://github.com/kawre/markup.nvim/issues/38)) ([99e3fb9](https://github.com/kawre/markup.nvim/commit/99e3fb9bb04ccc9ad5d84d137f9532a1e51efad9))

## [0.5.0](https://github.com/kawre/markup.nvim/compare/v0.4.0...v0.5.0) (2026-11-21)


### ⚠ BREAKING CHANGES

* update keyed rows reactively and correct layout and cleanup ([#33](https://github.com/kawre/markup.nvim/issues/33))

### Features

* inert elements, a held cursor, the view's height, and half borders that follow their style ([#32](https://github.com/kawre/markup.nvim/issues/32)) ([389693b](https://github.com/kawre/markup.nvim/commit/389693b58b6f61a726ae23f0b358f2def2fb309e))


### Bug Fixes

* update keyed rows reactively and correct layout and cleanup ([#33](https://github.com/kawre/markup.nvim/issues/33)) ([85b0064](https://github.com/kawre/markup.nvim/commit/85b00646a5d87abb7ecbeca788ae9118467ab60e))
* what manual testing turns up: &lt;CR&gt; presses, margins, flex sizing, max_width and overflow ([#34](https://github.com/kawre/markup.nvim/issues/34)) ([92637ac](https://github.com/kawre/markup.nvim/commit/92637ac36ca352ce3da4a3196b139f970e2c8542))

## [0.4.0](https://github.com/kawre/markup.nvim/compare/v0.3.0...v0.4.0) (2026-11-20)


### Features

* flowering Nerd Font loaders, and pick to choose what is drawn ([#28](https://github.com/kawre/markup.nvim/issues/28)) ([da23a0c](https://github.com/kawre/markup.nvim/commit/da23a0c87c9802804ce23cb90af76539de1aab4f))

## [0.3.0](https://github.com/kawre/markup.nvim/compare/v0.2.0...v0.3.0) (2026-11-20)


### Features

* let clients check a supported markup.nvim version range ([#24](https://github.com/kawre/markup.nvim/issues/24)) ([e7a3c53](https://github.com/kawre/markup.nvim/commit/e7a3c532302491a611be6c5d276e19a218ae8cb0))

## [0.2.0](https://github.com/kawre/markup.nvim/compare/v0.1.0...v0.2.0) (2026-11-20)


### Features

* versions, releases with prebuilt engines, and the skill as a Claude Code plugin ([#18](https://github.com/kawre/markup.nvim/issues/18)) ([44db648](https://github.com/kawre/markup.nvim/commit/44db648f92285989208a72ab23531948b41a02ca))
