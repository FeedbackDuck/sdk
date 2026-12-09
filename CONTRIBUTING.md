# Contributing

Thank you for your interest in Feedback Duck.

## Before you start

Open an issue before you start a large change. This keeps the work aligned.

## How to contribute

1. Open an issue. Describe the problem or the idea.
2. Wait for a reply from a maintainer.
3. Fork the repository.
4. Make the change on a branch.
5. Run `./scripts/verify.sh`. It must pass.
6. Open a pull request. GitHub Actions runs the same scripts.

## CI

One workflow, `.github/workflows/ci.yml`, runs on each pull request. It first lists the changed areas. Then it starts only the jobs for those areas:

- `android-sdk`: the Android SDK build and tests.
- `flutter-android` and `rn-android`: the wrapper checks and one example APK each.
- `android-smoke-flutter` and `android-smoke-rn`: a Maestro flow on an Android emulator. These jobs install the APK from the build job.
- `ios-sdk`, `flutter-ios`, and `rn-ios`: the same checks on macOS. These jobs run in parallel with the Linux jobs.

The `all-green` job is the only required check. It passes when every job that ran passed, or when a job was skipped because its area did not change.

iOS Maestro smoke runs only on a push to `main`, on the nightly schedule, on a manual run, and on a pull request with the `run-full-ci` label. Add the label when your change can affect the iOS app at runtime.

A docs-only change starts no build job.

CI skips one example build per runner. Linux jobs set `SKIP_IOS_BUILD=true`. macOS jobs set `SKIP_ANDROID_BUILD=true`. Local runs need no flags.

Fork pull requests get no secrets and a read-only token. Do not add a secret to `ci.yml`.

Keep changes small. One change per pull request.

## License

Your contribution is under the MIT license. Read `LICENSE`.

There is no Contributor License Agreement (CLA). You keep your copyright.
You grant the project a license to use your contribution under MIT.
