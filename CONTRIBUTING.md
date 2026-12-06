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

CI runs each wrapper script on its own runner. Linux jobs skip the iOS example build with `SKIP_IOS_BUILD=true`. macOS jobs skip the Android example build with `SKIP_ANDROID_BUILD=true`. Local runs need no flags.

Keep changes small. One change per pull request.

## License

Your contribution is under the MIT license. Read `LICENSE`.

There is no Contributor License Agreement (CLA). You keep your copyright.
You grant the project a license to use your contribution under MIT.
