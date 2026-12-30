This is a Blood package (`package.blood` + `.blood` files).
Run `blood guide` for syntax/laws, `blood guide std` for typed stdlib signatures, and `blood guide list` for all topics.
Run `blood check` and `tests/run` after edits. Plain `blood test` can't run the end-to-end cases: `tests/run` builds the binaries they need.
The Omarchy shell keeps a loaded QML file in memory until it restarts, and `reloadPlugins` does not change that. After an edit under `plugin/`, run `omarchy restart shell` before judging what the box looks like.
