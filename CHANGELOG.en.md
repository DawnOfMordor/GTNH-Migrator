# Changelog

[Русский](CHANGELOG.md)

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions correspond to Git tags.

## [0.5.9] — 2026-12-26

### Features

- The main window remembers the entered `.minecraft` paths of the old and new instances and restores them on the next launch.

[0.5.9]: https://github.com/DawnOfMordor/GTNH-Migrator/releases/tag/v0.5.9

## [0.5.8] — 2026-12-25

First public release of GTNH Migrator.

### Features

- Migrates 16 stock `wiki default` items: game and NEI settings, maps, worlds, resource packs, schematics, screenshots, shader packs and other data.
- Own files and folders in Unique rules: a rule has one path, the file or folder is copied to the same relative path in the new instance, and missing folders are created automatically.
- Rule-based plan: Add, Replace, No changes, Skip; file and folder icons and a path shown once.
- Same-name files are replaced with a backup; operations are journaled and the last migration can be rolled back.
- Editors for Unique rules and the `wiki default` base; base changes are saved with a backup.
- Russian and English interface, dark theme and a custom application icon.
- Minimal release archive: runtime files and `src/` sources only.

[0.5.8]: https://github.com/DawnOfMordor/GTNH-Migrator/releases/tag/v0.5.8
