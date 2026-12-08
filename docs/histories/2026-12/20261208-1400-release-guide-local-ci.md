# Release guide: local CI fallback

## Summary

Documented a local CI release route for when the GitHub `macos-26` runners are unavailable.

## Changes

- Added a "Local CI release" section to `docs/releases/RELEASE_GUIDE.md`: validate notes, build and sign with `pnpm run npm:pack`, build the Cursor Motion DMG, create the GitHub Release with `gh`, then publish to npm.
- Added a troubleshooting row for jobs that stay queued with no runner and cancel after about 15 minutes.

## Notes

- Found while releasing `0.3.12-vietairs.3`: run 47934147567 had both macOS jobs cancelled with no runner assigned.
