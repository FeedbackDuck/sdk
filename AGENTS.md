# Feedback Duck SDK — Agent Notes

- `docs/API.md` is the contract. Change it first, then both platforms in the same change.
- Both platforms load `contract/vectors.json` in tests. Never fork the vectors per platform.
- No third-party runtime dependencies. No analytics, logs of user text, or device IDs.
- Write docs in ASD-STE100. Conventional commits. No AI attribution.
- `./scripts/verify.sh` must pass before a commit on `main`.
