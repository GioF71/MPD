# GioF71 MPD Fork TODO

Pending improvements and maintenance tasks for this fork.

## Code improvements

- [x] Preserve normal `allowed_formats` matching when
  `integer_upsampling_allowed` does not match the input
  (`5c97166cc`).
- [x] Never select `SampleFormat::DSD` as an integer-upsampling target for PCM
  (`4538be513`).
- [ ] **#3** Use full format mask matching for
  `integer_upsampling_allowed` (`needle.MatchMask(...)` instead of comparing
  only sample rate), or explicitly document that only sample rate is
  considered.
- [ ] **#4** Align documentation and code for empty
  `integer_upsampling_allowed`: current code treats empty as "allow all
  input formats", while the old `ups-doc` commit says empty disables integer
  upsampling. Fix the documentation example to valid syntax, e.g.
  `44100:*:* 48000:*:*`.
- [ ] **#5** Either implement runtime attributes for `integer_upsampling` and
  `integer_upsampling_allowed` in `GetAttributes()` / `SetAttribute()` (and
  update the `attributes_mutex` comment), or remove the runtime claims from
  the documentation.
- [ ] **#6** Style and cleanup:
  - initialize `integer_upsampling` in the constructor initializer list;
  - remove unnecessary `this->`;
  - normalize indentation/braces to upstream MPD style;
  - review channel compatibility semantics (`>=` vs exact/wildcard);
  - clarify whether ratio 1 counts as integer upsampling and document
    `allowed_formats` ordering behavior;
  - consider a unit test for format-selection logic.

## Documentation

- [ ] Add a visible fork section to `README.md` on the default branch
  (currently `debian-packaging`): purpose, options, example config, install
  links (APT repo `/ Debian packages, Docker images).
- [ ] Add the two ALSA options to `doc/plugins.rst` with correct syntax and
  behavior, and to `doc/mpdconf.example`.
- [ ] Add a dedicated `FORK.md` (or `doc/fork.md`) describing the fork,
  selection rules, examples, limitations, branch/tag scheme, and how upstream
  updates are merged. Link it from `README.md`.
- [ ] Do not merge `ups-doc` as-is: it is based on an older upstream commit and
  reverts newer upstream docs. Re-apply only the ALSA doc additions onto the
  current `doc/plugins.rst`.

## Branch, packaging, and release

- [ ] Merge/cherry-pick `5c97166cc` and `4538be513` into `debian-packaging`
  (and keep fork docs on the default branch).
- [ ] Bump the Debian package version (for example `0.25.3+ups2-1`) when
  rebuilding with these fixes, update `debian/changelog`, and tag/publish a
  new release.
- [ ] Add a scheduled APT smoke test (weekly or monthly) that installs from
  `https://giof71.github.io/MPD` in a fresh `debian:trixie-slim` container,
  plus an install check after publishing.
- [x] Add Debian bookworm support with `trixie/v*` and `bookworm/v*` tag
  triggers, `apt-repo` persistent state, and suite-specific pools.
- [ ] Add `trixie/v*` and `bookworm/v*` tag rules to the `github-pages`
  environment deployment policy.
- [ ] Later: consider experimental sid support according to
  `doc/debian-repo.md`.
