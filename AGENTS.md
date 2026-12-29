# Inkfinity development and releases

## Pull requests

- Split independent features, bug fixes and cleanup into focused branches and pull requests. Include relevant tests and documentation. Keep unrelated local work and personal data out of commits.
- Merge dependencies first so each pull request against `main` shows only its own changes. Run the iOS workflow on the combined candidate, verify the checks, then merge into `main` and fast-forward local `main`.
- Treat a branch IPA as a test build. For completed app updates, publish the GitHub release and refresh the AltStore source in the same delivery. A request limited to a test branch or a draft takes precedence.

## Release checklist

1. Set `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml` above the latest published **and installed test** builds. Keep the bundle identifier stable for upgrades.
2. Run **Test and build Inkfinity** on the release candidate. If GitHub reports Apple Silicon capacity constraints, select the Intel runner in the workflow. Confirm all simulator tests pass. Verify the merged source tree matches the tested revision. If the build inputs changed, build and test again.
3. Download the matching `Inkfinity-unsigned` artifact. Check its digest against GitHub, unzip it and verify the IPA archive, iPhone arm64 executable, bundle ID, version, build, minimum iOS version, and bundled EN/RU resources.
4. Create a draft release targeting the merged commit, tagged `v<version>`. Upload the verified unsigned binary as `Inkfinity.ipa`. Include release notes, installation instructions and the IPA SHA-256. Verify the asset size and digest before publishing as latest.
5. Download the public asset without credentials and verify its checksum. Prepend the version to `altstore.json` in a separate release PR. Preserve older entries. Copy the build number, minimum OS, publication date, exact byte count and download URL from the published build and release.
6. Merge the feed PR. Verify the public feed, newest release and iLoader update path agree on the version and binary. Check the desktop updater in build-only mode where available. Leave installation and account prompts to the device owner.
7. Report the release link, merged PRs, checks and any remaining device-only checks. Keep release credentials and machine-specific updater settings out of the repository.
