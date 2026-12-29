# CLAUDE.md

## Project

Splash Button is a macOS Dock app that starts and stops [Splash](https://github.com/incoai/splash) models. It supports Splash only. Architecture: [docs/architecture.md](docs/architecture.md).

## Repository

- Development happens in a public GitHub repository.
- Author: Viktor Buzanov ([github.com/iiw](https://github.com/iiw)).
- License: MIT ([LICENSE](LICENSE)).

## Rules

- All documentation, code comments and commit messages are written in English only.
- Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/).
- The repository is public: never commit sensitive data or personal information, such as local paths, model lists or settings of a real user.
- Keep `docs/architecture.md` and the settings tables in `README.md` up to date in the same change.
- Run `make test` before every commit.
- No dependencies, and nothing that needs Xcode: the app must build with the Command Line Tools.
