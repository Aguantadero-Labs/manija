# Installing Manija

Manija needs macOS 14 or later, on Apple silicon or Intel. There are four
ways to get it. The app is not notarized by Apple (there is no paid developer
account behind it), which is why the first one takes extra steps.

**Download it.** Get `Manija-<version>.zip` from the
[latest release](https://github.com/Aguantadero-Labs/manija/releases/latest), unzip it
and move Manija to Applications. The first time, macOS will not open it:

1. Open Manija. macOS says it could not verify the app; choose **Done**.
2. Open **System Settings > Privacy & Security**, scroll to **Security** and
   choose **Open Anyway** next to the line about Manija.
3. Confirm with your password or Touch ID. It opens normally from then on.

**Or install it from a terminal:**

```sh
curl --proto '=https' --tlsv1.2 -fsSL https://raw.githubusercontent.com/Aguantadero-Labs/manija/main/scripts/install.sh | sh
```

This downloads the same zip, checks it and puts the app in /Applications,
replacing the one there. What `curl` downloads is not marked as downloaded, so
macOS does not hold it back; that also means macOS checks nothing, and you are
trusting this repository. The script is
[short](../scripts/install.sh). Run it again to update.

**Or with Homebrew:**

```sh
brew install aguantadero-labs/tap/manija
```

The cask is in [Aguantadero-Labs/homebrew-tap](https://github.com/Aguantadero-Labs/homebrew-tap).
It installs the same zip, checked against the digest in the cask, and takes
off the mark that makes macOS hold the app back, so it opens straight away;
as with the script, macOS then checks nothing. The cask follows the latest
release within the hour. Homebrew knows the app updates itself: when it
already has, `brew upgrade` only notes the new version, and it replaces the
app only when the app is older than the cask. `brew uninstall manija` removes
the app, and `brew uninstall --zap manija` its settings and saved windows too.

Installed any of these ways, Manija then updates itself. It asks at its second
launch whether to look for new versions by itself, and **Manija > Check for
Updates…** looks at once. It installs only an update signed with the
project's key. Settings (⌘,) turns the looking off.

**Or build it**, which needs Xcode: `scripts/build-prod.sh --install`, as
described in [Building](building.md#the-production-app). An app built on the Mac it runs on is
never held back. A copy built this way updates itself to the released app
like any other.

To check a download against the source, run the Release workflow from its
tag on a fork of the repository, as
[releasing.md](releasing.md#where-it-is-built) describes: it builds without
signing and ends with a `sha256` line, and the release notes carry the same
one when the two apps are the same, byte for byte. A build on your own Mac differs from the released one in the binary,
and in nothing else, because paths that differ between computers shape it
([releasing.md](releasing.md#where-it-is-built)).
