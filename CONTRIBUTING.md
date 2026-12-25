# Contributing to Veylit

Thanks for helping. Bug reports, fixes, docs and testing on hardware we don't have are all welcome.

## Before you start

- Look through the [open issues](https://github.com/code-savan/veylit/issues) and
  [pull requests](https://github.com/code-savan/veylit/pulls) so two people don't build the same thing.
- For a larger feature, or a change to how the island behaves, open an issue first to agree on the approach.

## Set up

You need macOS 14 or later, the Xcode Command Line Tools with the macOS 26 SDK, and CMake (only to build the app).

```sh
git clone --recurse-submodules https://github.com/<you>/veylit.git
cd veylit
brew install cmake
```

There is no Xcode project: the scripts call `swiftc` directly. The [source map](README.md#source-map) says what each file does.

## Test

```sh
./scripts/test.sh
```

It compiles the app's sources once per suite, so it takes several minutes, and stops at the first suite that fails.
`GlassTests` skips its check unless your terminal has the Screen Recording permission.

**"plugin for module 'SwiftUIMacros' not found"** means the Command Line Tools are using the macOS 27 SDK.
Point them at the macOS 26 one:

```sh
ls /Library/Developer/CommandLineTools/SDKs     # see which you have
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk ./scripts/test.sh
```

New behaviour should come with a test where it can. A new file in `tests/` also needs adding to the list in `scripts/test.sh`.

## Build

```sh
./scripts/build.sh    # build/Veylit.app and Veylit.dmg
```

## Open a pull request

1. Branch from `main` and keep it to one change.
2. Run the tests.
3. Say what was wrong or missing, what changed, and how you checked it. Include the Mac and macOS version.
4. For anything visible, add a screenshot or a short recording.
5. Link the issue, for example `Closes #1`.

Leave the version number and release steps to the maintainer.
