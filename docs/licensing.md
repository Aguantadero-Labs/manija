# Licensing

Manija is under the [Apache License 2.0](../LICENSE). This says what that asks
of the repository, and what to do when something changes.

## The files

- **`LICENSE`** is the license's text exactly as apache.org publishes it
  (`https://www.apache.org/licenses/LICENSE-2.0.txt`). Never edit it, not even
  the `[yyyy] [name of copyright owner]` at the end: that part is a template
  for others to copy, and GitHub recognises the license by the text being
  untouched.
- **`NOTICE`** holds the credit: the name, the copyright line and where the
  project lives. The license makes everyone who passes Manija on, changed or
  not, pass this file on too, so it is where the attribution is enforced.
- **The name and the logo** are not licensed (section 6 of the license). The
  README says so in words; nothing is registered.

Source files carry no license header. The license recommends one but does not
ask for it, and `LICENSE` at the root covers the whole repository.

## Upkeep

- **A new year**: nothing. The year in `NOTICE` is the year of first
  publication and stays.
- **A new dependency compiled into the app, or shipped in its bundle** as
  Sparkle's framework is: add its license to the loop in
  `scripts/build-prod.sh` that fills `Contents/Resources/Licenses`. If it is
  under Apache 2.0 and ships a `NOTICE` of its own, copy that into the bundle
  beside its license as well; the license requires it. Its text does not go
  into Manija's `NOTICE`.
- **Code copied from another project** (Herdr, say, which is Apache 2.0 too):
  keep the copyright and license notices that came in its files, say in the
  file that it was changed if it was, and add the project's `NOTICE` lines to
  ours under a heading naming it. Being inspired by a project asks for
  nothing; the README's acknowledgements are a courtesy.
- **The agents' marks** (`Sources/Manija/AgentLogos.swift`) are path data
  copied from lobe-icons (MIT) and from Aider's repository (Apache 2.0).
  Neither ships a `NOTICE`; their licenses are kept in `Resources/Licenses`
  and copied into the bundle by `scripts/build-prod.sh`. Another mark from
  either source needs nothing more; one from a new source needs its license
  added the same way, and a source with no license (Factory's, for Droid) is
  noted in the file. The marks are their owners' trademarks, used only to
  name each agent.
- **Keep `NOTICE` short.** Whatever is in it, every fork and redistributor has
  to carry forever. Thanks and acknowledgements go in the README.
- **Contributions**: a pull request comes in under Apache 2.0 by section 5 of
  the license, with no agreement to sign. Contributors keep their copyright;
  `NOTICE` names the project's author, not each of them. Changing the license
  again would need every contributor's consent from then on.
- **Releases**: nothing by hand. The production build puts `LICENSE` and
  `NOTICE` in the bundle at `Contents/Resources/Licenses/Manija/` and stops
  if either is missing. The source archive GitHub attaches has both at its
  root.
- **Where the license is named**: the README's License section, the website
  (`site/index.html` in the
  [website's repository](https://github.com/Aguantadero-Labs/manija-web),
  under the download button and in the footer), and the
  decision in [gaps.md](gaps.md). Change all of them together.
