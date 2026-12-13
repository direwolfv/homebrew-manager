# Homebrew Manager

A small native macOS app for Homebrew. It runs `brew` for every action and shows you
exactly what it ran.

- **Packages:** browse formulae and casks, see what's outdated, and upgrade with step
  progress (Downloading, Installing, Finishing). Details include dependencies, caveats and license.
- **Upgrade queue:** click Upgrade on several packages; brew runs one at a time, so the rest wait
  as Queued and each starts as soon as the one before it finishes.
- **Release notes:** an outdated package's details show what's new in the next version, when the
  project is on GitHub. This sends the project's name and version to api.github.com.
- **Search & install:** search all of Homebrew and install formulae or casks.
- **Uninstall:** uninstall a package, or purge it. Purge removes a cask's app data
  (`--zap`), or a formula's leftover dependencies (`autoremove`).
- **Vulnerabilities:** installed formulae are checked against OSV.dev with `brew vulns`.
  This sends their names and versions to OSV.dev. Casks aren't checked.
- **Self-updating apps:** casks that update themselves show when they're behind, and Upgrade All
  includes them (`brew upgrade --greedy-auto-updates`).
- **Maintenance:** see the download cache and clean it up, and remove dependencies nothing
  needs any more.
- **Commands:** every `brew` command the app runs, with its status, timing and output (⇧⌘T).
- **Admin password:** some casks run `sudo`. The app asks for your password only then, checks
  it, and keeps it in memory until brew finishes. It's never written to disk.

Personal tool. Not affiliated with or endorsed by Homebrew.

## Requirements

- macOS 14 or newer
- [Homebrew](https://brew.sh) in `/opt/homebrew` or `/usr/local`
- Xcode Command Line Tools (`xcode-select --install`)

## Run

```sh
swift run                # quick dev run, no app bundle (steps that need sudo fail here)
./app/build.sh           # builds "Homebrew Manager.app" in the repo root
open "Homebrew Manager.app"
```

## License

ISC — see [LICENSE](LICENSE).
