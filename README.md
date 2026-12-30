<p align="center">
  <a href="https://ration.sh"><img src=".github/ration-banner.svg" alt="Ration: every Claude, Codex and Cursor account in one menu bar" width="880"></a>
</p>

<p align="center">
  <a href="https://github.com/IZZY-Agency/ration/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/IZZY-Agency/ration/ci.yml?branch=main&amp;label=CI" alt="CI"></a>
  <a href="https://github.com/IZZY-Agency/ration/releases/latest"><img src="https://img.shields.io/github/v/release/IZZY-Agency/ration?label=macOS%20app&amp;color=f5c518" alt="macOS app release"></a>
  <a href="https://github.com/IZZY-Agency/homebrew-tap"><img src="https://img.shields.io/badge/brew-izzy--agency%2Ftap%2Fration-f5c518" alt="Homebrew cask"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/IZZY-Agency/ration" alt="MIT license"></a>
</p>

# Ration

Know your Claude, Codex and Cursor limits before you hit the wall.

Ration is a native macOS menu-bar app that shows how much of each AI
subscription's window you have used, when it resets, and warns you before
you are blocked. It reads the same usage numbers each provider's own site
shows, from your own signed-in session, on your Mac.

[Website](https://ration.sh) ·
[Releases](https://github.com/IZZY-Agency/ration/releases) ·
[Issues](https://github.com/IZZY-Agency/ration/issues)

## What it does

- **Claude Code account switching.** Move Claude Code to another of your
  Claude accounts in one click, from the account's row in the popover or the
  Focus layout; open Claude Code sessions follow within 30 seconds, with no
  new login and no restart. Optionally, switch automatically when the account
  in use passes a limit you choose (75% of the weekly limit by default), to
  the remembered account with the most room.
- **Codex account switching.** Move Codex to another of your ChatGPT accounts
  in one click, with SWITCH on the account's row or in the Focus layout.
  Optionally, switch automatically when the account in use passes the share
  of its weekly limit you choose (75% by default), to the remembered account
  with the most room. A switch applies to new Codex sessions: restart the
  running ones, the ChatGPT app's Codex too. Remembered sign-ins stay in your
  login Keychain.
- **Live meters per window.** Claude 5-hour (not on Ultra), weekly and Fable
  weekly (Max and Ultra); ChatGPT / Codex 5-hour and weekly; Cursor's usage-based spend for the
  current billing period.
- **A compact popover.** Each account takes two lines: its name, then every
  limit as a thin bar with its percent and reset side by side. Accounts you're
  not using fold to one line around their tightest limit; click one to unfold
  it. The list grows with your accounts and scrolls only when the screen runs
  out.
- **Rings in the menu bar.** One ring per account, filled in the provider's
  colour, with a green dot on the account you are using right now. The Ration
  icon steps aside while rings show.
- **The ring bar** (off until you turn it on). The same gauges in a glass bar
  at any edge of the screen, as a thin rail or as capsules with each
  account's name and share left. Hover a gauge for its limits and resets,
  click it to open Ration. It never takes focus, can hide until the pointer
  reaches its edge, and resizes like the Dock.
- **Reset countdowns**, and a soonest-reset summary at the top of the popover.
- **Alerts at your thresholds.** A warning and a critical percentage per
  window, for a provider or for one account of it, and dollar thresholds for
  Cursor. Each crossing goes to a notification,
  to a small panel that drops from the menu bar, or both. It fires once per
  crossing and re-arms when the window resets. Privacy mode keeps account
  labels and exact usage out of notifications.
- **Usage-limit resets.** The free resets Claude and Codex give you, with
  their expiry, under each account in the popover. An alert when one arrives
  and again a set number of days before it expires. Ration only shows them:
  you use them on the provider's own page.
- **Credits.** A Claude account's usage credits (the money that pays for
  Claude past a plan limit) under the account, marked off when claude.ai won't
  spend them, with each grant and its expiry in Settings and a warning before
  one expires; a ChatGPT account's Codex credits under the account.
- **History.** Daily burn for one account or all of them overlaid, an
  hour-of-day heatmap, and a burn-rate projection.
- **Billing-cycle utilisation.** How much of the plan you used since your
  renewal day: the average weekly load for Claude, the average weekly peak for
  ChatGPT, over the hours Ration actually watched.
- **Several accounts per provider**, grouped, with pause and resume that keeps
  the sign-in, and optional sorting by soonest reset.
- **Claude warm-up.** Start the 5-hour window (Pro and Max) the moment it
  resets, except during the hours and holidays you mark quiet, and never when
  the weekly allowance is already spent. On by default for newly added Claude
  accounts; switch it off per account.
- **Which account next.** When the account you're using nears its limit and
  another account on the same provider has clearly more room, Ration names it
  in the popover, the notification and the alerts panel, comparing real plan
  capacity (Claude Pro, Max, Ultra; ChatGPT Plus, Pro 5x/20x), not just percentages.
- **Focus layout.** One big number for the subscription you're using, what's
  nearly spent, and where to go next; switch from the popover header.
- **API spend.** This month's spend for an Anthropic or OpenAI organization,
  from its Admin key, with an optional monthly budget and alerts. Add API
  Account asks for the vendor first, then its Admin key.
- **Claude plan value** (off until you turn it on). What your Claude Code use
  would cost at Anthropic's API list prices, from its local session logs: the
  total for all your Claude accounts over the last 30 days, each account's
  share since Ration started tracking (the logs don't say which account did
  the work), a breakdown by model and tokens, and daily bars in History.
- **Statistics** (needs Claude plan value or Codex usage turned on). A window
  with the tokens each model used, in and out, and what they would cost at the
  vendor's API list prices: a bar per day, and a row per model with input,
  cache writes, cache reads, output and price. Codex usage has its own switch
  in Settings › Features and is not split by account.
- **Keep awake.** Keep awake (off until you turn it on) holds the Mac from
  idle sleep while an account is in use, so an agent run does not end in a
  sleeping Mac; it applies on the power adapter, the display still sleeps, and
  a closed lid still sleeps the Mac. The popover's eye holds the Mac for 30
  minutes to 8 hours, or until you turn it off, whether or not anything is in
  use, with the display kept on; the popover's status strip shows the hold,
  and it ends with the app or with the switch. While the switch is on, the
  menu bar and the ring bar carry the same eye: a grey outline at rest, filled
  blue while the Mac is being kept awake.
- **Feature switches.** Switch suggestions, Claude warm-up, in-use detection
  and keep awake can each be turned off in Settings, and credits, resets and
  token burn can be shown or hidden per provider; Claude plan value, Codex usage
  and keep awake start off.
- **English, French and Ukrainian.** Follows your macOS language, or pick one
  in Settings → General → Language.
- **Light or dark.** Follows macOS, or pick Light or Dark in Settings. Every
  text colour meets WCAG AA contrast in both, and Increase Contrast and
  VoiceOver are supported.

## Privacy

Ration has no server, no telemetry and no account of its own.

You sign in on the provider's own page inside the app. Each account gets its
own isolated WebKit data store, and Ration reads the usage endpoints that the
provider's usage page itself calls, plus each Claude account's usage-credit
balance and grants and the credit figure in ChatGPT's usage response.
Everything it keeps lives in the app's
sandbox container at `~/Library/Containers/agency.izzy.ration/` and never
leaves your Mac. Removing an account deletes its data store.

API accounts are the one exception: the Admin key you paste for an Anthropic
or OpenAI organization is stored in your login Keychain, sent only to that
vendor's admin API to read the organization's cost and usage reports, and
deleted from the Keychain when you remove the API account.

Claude Code switching works on your Mac only. When you remember a Claude Code
sign-in, Ration keeps a copy of it in your login Keychain (not synced). To
switch, it reads and writes Claude Code's own sign-in entry in the Keychain and
the account section of `~/.claude.json`, and sends none of it anywhere. Ration
writes that entry with macOS's `security` tool, the way Claude Code does; when
the entry is large it goes on that tool's command line, where other processes
on your Mac can see it for the moment it runs, as they can each time Claude
Code saves it. Forget all sign-ins deletes Ration's copies.

Codex switching works on your Mac only too. When you remember a Codex sign-in,
Ration keeps a copy of it in your login Keychain (not synced). To switch, it
reads and writes `~/.codex/auth.json`, which the ChatGPT app's Codex also uses,
directly: no command line carries a token, and Ration sends none of the
remembered sign-ins anywhere. Its own folder keeps the sign-in ids, their links
to your accounts and its last 500 switches. Forget all sign-ins deletes
Ration's copies, the links and the switch history; Codex stays signed in to
whatever it uses now. A remembered copy can stop working if that account is
refreshed elsewhere (the ChatGPT app, another Mac); Ration then asks you to
sign in and Remember again.

Claude plan value is off until you agree to it and choose Claude Code's
projects folder. Ration then reads Claude Code's local session logs in that
folder and the account section of `~/.claude.json`. From each reply it keeps
a hash of its id, its time, model, what sets its price, and its token and web
search counts; from the sign-in, which Claude account and organization it was,
whether it was a subscription or an API key, and when it was read or switched.
It never keeps prompts, replies, code, keys or file and project names. Stop and
forget deletes everything it counted and the folder permission.

Codex usage works the same way, with its own switch and its own consent. You
choose Codex's folder; Ration opens only the session logs in its `sessions` and
`archived_sessions` folders. From each reply it keeps a hash of its id, its
time, model, what sets its price, and its token counts, in a store of its own.
Turning it off deletes them and the folder permission.

Keep awake asks macOS, through the app's own process, to hold off idle sleep
(the same request `caffeinate -i` makes); the eye button's hold also keeps
the display on (`caffeinate -d`). It changes no setting, writes nothing, and
ends when Ration quits or crashes. `pmset -g assertions` lists the hold under
Ration while it is live.

## Install

Requires macOS 26 or newer. Universal binary for Apple silicon and Intel,
signed with a Developer ID and notarized.

Either download the `.dmg` from the
[latest release](https://github.com/IZZY-Agency/ration/releases/latest), drag
Ration to Applications and open it, or use Homebrew:

```sh
brew install --cask izzy-agency/tap/ration
```

The cask lives in [IZZY-Agency/homebrew-tap](https://github.com/IZZY-Agency/homebrew-tap)
and installs the same signed, notarized build; `brew upgrade` keeps it current.

Ration lives in the menu bar; there is no Dock icon. Press ⌥⌘U to open its
window from anywhere, and ⌘, for Settings. With the popover open, ⌘R
refreshes, ⌘D dismisses the alerts panel and ⌘Q quits.

## Build from source

You need Xcode 26.6 or newer and [xcodegen](https://github.com/yonaskolb/XcodeGen).

```sh
make build       # generates Ration.xcodeproj with xcodegen, then builds
make unit-test   # runs the unit tests
```

`make release` produces the shippable app, but it needs the IZZY.Agency
Developer ID identity and notarization credentials, so it only works for the
maintainers.

## How this repository is maintained

Ration is developed in a private repository. Each release is published here as
a single commit tagged with its version, so this tree always matches the
shipped build. Bug reports and feature requests go in
[Issues](https://github.com/IZZY-Agency/ration/issues). Pull requests are
welcome: accepted changes are applied to the private tree and credited here in
the changelog.

## License

[MIT](LICENSE). The bundled typefaces Space Grotesk and Space Mono are licensed
under the SIL Open Font License 1.1; their license texts ship next to the font
files in `Ration/Resources/Fonts/`. The bundled decoder from
[Zstandard](https://github.com/facebook/zstd), which reads Codex's compressed
logs, is under the BSD license in `Ration/ThirdParty/zstd/`.
