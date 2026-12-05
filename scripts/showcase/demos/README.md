# Showcase demos

These UIs exist only to be recorded for the showcase video and screenshots.
They are for presentation, and are not ready to use.

- Much of the data is made up (Jira, pull requests, CI). Where a demo does
  read something real, such as `docker ps` or a git repository, it reads
  just enough for the recording, with no handling for anything else.
- They run only inside the recording setup in `scripts/showcase/`, which
  loads them with `require("demos.…")`.
- They are tuned to look good on camera, not written as examples of how to
  use mochi. They may skip error handling and cleanup, and may change or
  disappear at any time.

To learn mochi, read the [README](../../../README.md), the
[docs](../../../docs/) and the [examples](../../../examples/) instead.
