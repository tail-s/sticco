# Contributing to Sticco

Thanks for helping! Sticco is meant to stay small: notes that are quick to write, safe on disk, and private.

## Reporting a problem or an idea

Open an [issue](https://github.com/tail-s/sticco/issues/new/choose) with the bug or idea form. For typing problems,
say which input method you use (for example 2-Set Korean or Japanese Romaji). Keep anything private out of screenshots.

## Making a change

1. For anything bigger than a small fix, open an issue first so we can agree on the approach.
2. Build, run and test as described in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md). `swift test` must pass.
3. Try your change in the app. Build a copy with its own bundle identifier, so it runs next to your own Sticco
   without touching its settings or alarms, and point it at a scratch folder to keep your notes out of it:

   ```bash
   BUNDLE_ID=io.github.tail-s.sticco.dev scripts/build-app.sh
   STICCO_DATA_DIR=/tmp/sticco-test build/Sticco.app/Contents/MacOS/Sticco
   ```
4. Text the user sees lives in `Sources/Sticco/Settings/Strings.swift`, in English, Korean and Japanese. Add all
   three; if you can't write one of them, use English there and mention it in the pull request.
5. List anything a user would notice under `[Unreleased]` in [CHANGELOG.md](CHANGELOG.md).
6. Code, comments and commit messages are in English. Match the style of the code around your change.

Themes can be shared without touching the code: see [docs/THEMES.md](docs/THEMES.md).

## License

By contributing, you agree that your contribution is licensed under the [MIT License](LICENSE).
