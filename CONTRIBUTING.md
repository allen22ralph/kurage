# How work on Kurage is organised

## Issues

Every bug and feature starts as an issue, so it can be followed from report to release.

- **Bug:** something doesn't work as it should. The form asks for the device, the Kurage version and the app log (Settings > Troubleshooting > App log > Copy).
- **Feature:** something new, or a change to how something works.

## Branches

| Branch | What it holds |
|---|---|
| `dev` | The next release as it's built: every change lands here first. Betas are cut from it. The default branch. |
| `main` | The latest stable release. It only changes when a stable release is made. |
| `feature/…`, `fix/…`, `chore/…` | One issue's work, branched from `dev`. |

## A change, from issue to release

1. **Branch from `dev`**, named for the change: `feature/download-folder`, `fix/row-entrance`.
2. **Open a pull request into `dev`.** Say what someone using Kurage will notice, and put `Closes #12` in it so the issue closes when it merges. CI analyzes and tests every pull request; it has to pass.
3. **Merge into `dev`.** The change is in the next beta.

## Releases

Versions are tagged `vX.Y.Z`; a tag starts CI, which builds Windows and Android and makes a draft release. Its notes come from `release-notes/<tag>.md`, written for the people using the app, and committed before the tag.

- **Beta:** tag `dev` as `vX.Y.Z-beta.N`. It goes to people on the Beta update channel.
- **Stable:** open a pull request from `dev` into `main`, merge it, and tag `main` as `vX.Y.Z`. It goes to everyone. `main` is protected: it only takes pull requests that pass CI.

The draft's Android builds are then signed with the release key and the release is published (`tool/release-android.ps1`).

Every release's notes carry the Android TV note until the TV layout has been tested.

## Before a pull request

- `flutter analyze` and `flutter test` pass.
- Tried on the devices it touches (Windows, Android phone, Android TV).
- Commit messages and pull request text describe the change itself. Keep out personal details, server addresses and home setups.
