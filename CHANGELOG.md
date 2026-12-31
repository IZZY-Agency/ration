# Changelog

## 1.15.1

- Ration uses much less energy. When macOS runs low on memory it drops the
  pages Ration reads usage from, and Ration loaded each provider's whole
  website again at the next check. It now loads an empty page at the
  provider's address instead, and the website itself only after a launch, once
  a day, or when the provider refuses the empty page.
- Claude plan value is worked out when something changed, not every minute.

## 1.15.0

- New: a Statistics window, opened from the popover next to History. It shows
  how many tokens each model used, in and out, and what they would cost at API
  list prices, per day and per model.
- New: Codex usage. Turn it on in Settings › Features and choose Codex's
  folder, and Ration counts Codex's tokens from its session logs, compressed
  ones included. Off by default. Codex's use is shown as a whole, not per
  account: its logs don't say which account used a resumed session.
- Claude plan value knows the current models: Fable 5.2, Opus 5.6, Sonnet 5.6
  and Haiku 5.5 now have a price, so their use is no longer missing from the
  total. Prices are Anthropic's list prices of December 30, 2026.
- Sonnet 5.5 cache reads cost half of what Ration counted before.
- Haiku 5.5 is priced by prompt length, with Anthropic's higher rate above
  100,000 tokens. Use that earlier versions counted shows as "at least".
- Stop and forget is finished at the next launch if Ration quits half way, and
  says so when it can't delete the counts.
- Claude plan value says when it can't read its folder, and asks for access
  again when another folder has taken its place.
- Ration never deletes its plan value counts by itself, even when it can't read
  them. Only Stop and forget does.

## 1.14.0

- An account can have its own alert thresholds. In Settings, open the
  account and turn on Alerts › Own thresholds for this account: it gets a
  warning and a critical percentage for each of its limits, in place of its
  provider's. They start from the provider's numbers, so nothing changes
  until you type. Notifications, the drop, Focus and switch advice all use
  them, and the Alerts pane names the accounts that have their own. Notify
  and Drop stay per provider.
- Lowering a threshold no longer alerts on a limit that has already reset
  since Ration last read it.
- Quitting right after you change a threshold keeps the change and still
  sends the alert it caused.

## 1.13.4

- Switching Claude Code accounts is more careful with `~/.claude.json`. Ration
  writes only your own regular file: it no longer follows a symbolic link,
  never creates the file, and never overwrites one it can't read back. When
  the file is not one it will write, the switch stops before your login
  changes.

## 1.13.3

- Automatic Claude Code switching set to the 5-hour limit now works when
  Claude Code is on an Ultra account. Ultra has no 5-hour limit, so the rule
  watches that account's weekly limit instead. Accounts with a 5-hour limit
  are still measured on it, and one whose 5-hour figure can't be read never
  triggers a switch. The switch notification names the limit it measured, and
  Settings › Claude Code says so under the Limit picker.

## 1.13.2

- Claude's new plan names: Max 5x is now Max and Max 20x is now Ultra, on the
  cards, in Settings and in switch advice. Accounts you already added keep
  their plan.
- A verified Ultra account has no 5-hour limit. Its row shows only its Fable
  and weekly limits, its Settings say warm-up has no window to start, and its
  ring in the menu bar and the ring bar shows the weekly limit when the Claude
  ring is set to 5 hours. Pro, Max and any account that still reports a
  5-hour limit keep it everywhere: gauges, alerts, warm-up and switching.
- Switch advice sizes Ultra at 10× Pro, the weekly allowance Anthropic lists
  for it (it was 20×). Max stays at 5×.
- Claude Code switching can move to an Ultra account: the 5-hour limit counts
  only where an account has one. A 5-hour figure Claude reports but Ration
  can't read counts as unknown, so Ration never suggests or switches to that
  account on a guess.
- An Ultra account you're using shows IN USE again, and its ring gets the
  in-use dot: Ration reads its activity from the weekly limit once the 5-hour
  one is gone.

## 1.13.1

- An account's limits share the whole row in the popover: a ChatGPT account
  with only the weekly limit shows it across the row, and an account with a
  5-hour and a weekly limit splits the row in half. Claude's three limits
  (Fable, 5-hour, weekly) keep a third each.

## 1.13.0

- A more compact popover. Each Claude and ChatGPT account is a borderless row:
  its name, plan, IN USE and the Claude Code or Codex control on one line, then
  every limit as a thin bar with its percent and reset side by side. The
  account in use keeps its green tint, and sparklines show on the accounts in
  use and on the ones you unfold.
- Accounts you're not using fold to one line around their tightest limit.
  Click a folded line or its chevron to unfold it, and the name line or the
  chevron to fold it again; Ration remembers each account's choice. Switch
  shows on an unfolded row. Turn folding off in Settings › Display › Popover
  (Fold accounts not in use).
- The account list takes the room your screen has: the popover grows with
  your accounts and scrolls only when it would run past the screen, instead of
  scrolling past the fourth account.
- A click on a countdown shows the exact reset time on its own line under the
  bar; click the countdown again to hide it.
- The keep-awake notice and the hidden alerts drop share one strip under the
  popover's header.
- With Claude plan value on, each account's share is one line under the Claude
  accounts instead of a line on each account.
- VoiceOver reads each account as one sentence, says when a row is folded, and
  names the chevron Expand or Collapse.
- Everything new is in French and Ukrainian too.

## 1.12.0

- Keep awake: while an account is in use, Ration keeps the Mac from idle
  sleep, so an agent run doesn't end in a sleeping Mac. It holds only on the
  power adapter, the display still sleeps, and a closed lid still sleeps the
  Mac. Turn it on in Settings › Features (it is off by default).
- The eye button in the popover keeps the Mac awake for 30 minutes to 8 hours,
  or until you turn it off, whether or not anything is in use and on battery
  too, with the display on and no screensaver. A banner shows the hold, and it
  ends when Ration quits or Keep awake is turned off.
- While Keep awake is on, the menu bar and the ring bar carry the same eye,
  grey at rest and blue while the Mac is kept awake. `pmset -g assertions`
  lists the hold under Ration.
- Codex account switching: move Codex to another of your ChatGPT accounts in
  one click, with the Switch button on a ChatGPT card or the Codex line in
  Focus. The card of the account Codex uses wears a CODEX tag. Remember each
  account's sign-in once in Settings › Codex, where you can also link it to
  its account, switch to it or forget it. Ration keeps its copies in your
  login Keychain as its own items (not synced) and sends them nowhere.
- Automatic Codex switching (off until you turn it on): when the account Codex
  uses passes the share of its weekly limit you choose (75% by default),
  Ration moves Codex to the remembered account with the most room, never to
  one already past it, and tells you. It starts once you confirm that Codex
  uses its default sign-in file, and pauses after a switch that doesn't go
  through until you resume it.
- Only new Codex sessions use the switched account: restart the running ones,
  the ChatGPT app's Codex too, since it shares Codex's sign-in file. That
  file, `~/.codex/auth.json`, is the one new place outside its sandbox that
  Ration reads and writes.
- Claude Code switching no longer loses the links between remembered sign-ins
  and your accounts, or its automatic switching settings, when a refresh runs
  before Ration has loaded them at launch.
- Everything new is in French and Ukrainian too.

## 1.11.0

- The ring bar: the menu bar's gauges in a glass bar at the left, right, top or
  bottom of the screen, big enough to read at a glance. It never takes focus
  from the app you are in. Turn it on in Settings › Display › Ring Bar (it is
  off by default) and choose Rail, small rings in a thin strip, or Capsules,
  each gauge with its share left and its account's name. Subscriptions and API
  accounts each get their own glass. Hover a gauge for its limits and resets;
  click it to open Ration.
- Resize the ring bar like the Dock: drag anywhere on it but a gauge. The
  pointer changes over the bar and a grip appears beside it. The Size slider in
  Settings does the same.
- Auto Hide keeps the ring bar out of sight until the pointer reaches its edge.
- Right-click the ring bar to turn Auto Hide on or off, change its style or
  edge, or open its settings.
- Settings › Display › Rings chooses, for each account, whether its gauge shows
  in the menu bar, in the ring bar, or in both. New accounts show in both.
- Settings has two new panes. Display holds the popover, the gauges, the menu
  bar, the ring bar and the rings; Features holds the feature switches that
  were in General.
- VoiceOver reads each ring bar gauge in one sentence and can open Ration from
  it. Increase Contrast makes the unfilled part of every gauge stronger, in the
  menu bar too, and menu-bar tooltips no longer repeat a provider's name when
  the account's label already starts with it.

## 1.10.0

- Usage credits on Claude cards: the balance of an account's usage credits, the
  money that pays for Claude past a plan limit, marked "off" when claude.ai's
  switch for them is off. The account's settings list each grant with what is
  left and when it expires, and Ration warns a set number of days before a
  credit expires, as a notification, a line in the drop, or both.
- Codex credits on ChatGPT cards: the credit balance ChatGPT reports with its
  usage, also in the account's settings.
- Show per provider: Settings › General › Features now shows or hides credits,
  resets and token burn (Claude plan value) separately for Claude and ChatGPT.
  Off hides it on that provider's cards and settings and silences its alerts.
  All are on by default, and the earlier Resets and Usage credits switches carry
  over.
- Add API Account works like Add Account: pick Anthropic API or OpenAI API, then
  paste its Admin key. An Admin key for the other platform is refused with a
  pointer back.
- The Ration icon steps aside in the menu bar while account rings show, and
  comes back when there are none.
- Anthropic API accounts no longer fail on the first day of a month: Anthropic
  reports whole days only, so the card shows $0 so far, and a revoked key is
  still reported.
- Pressing ⌘, twice opens Settings once.

## 1.9.0

- Claude Code account switching: move Claude Code to another of your Claude
  accounts in one click, with the Switch button on a Claude card or the Claude
  Code line in Focus. The card of the account Claude Code uses wears a CLAUDE
  CODE tag. Open Claude Code sessions follow within 30 seconds, with no new
  login and no restart. Remember each account's sign-in once in Settings ›
  Claude Code; Ration keeps its copy in your login Keychain (not synced) and
  sends it nowhere.
- Automatic switching (off until you turn it on): when the account Claude Code
  uses passes the limit you choose (75% of the weekly limit by default, or the
  5-hour or Fable limit), Ration moves Claude Code to the remembered account
  with the most room, never to one already past it, and tells you. A switch
  that can't complete is undone, and automatic switching pauses until you
  resume it.
- Claude plan value (off until you turn it on): what your Claude Code use
  would cost at Anthropic's API list prices, next to your plan. After you agree
  and choose Claude Code's projects folder, Ration counts its local session
  logs. The popover shows the total for all your Claude accounts over the last
  30 days (or 7 days, this month, or the billing cycle), each Claude card shows
  its own share, Settings breaks it down by model and tokens, and History has
  daily bars. Claude Code's logs don't say which account did the work, so per
  account Ration counts only the time since it started tracking. It keeps a
  hash of each reply's id, its time, model and token counts, never prompts,
  replies, code or file names, and Stop and forget deletes everything it
  counted.
- The suggestion of which account to switch to no longer appears while you are
  already using an account with room.

## 1.8.1

- After you dismiss the alerts drop, the popover says it is hidden until a
  limit resets, with a Show now button to bring it back sooner.
- Anthropic budget notifications say "through yesterday", like the card:
  Anthropic reports whole days only.
- An API account whose Admin key is missing from the Keychain no longer tries
  to read it on every refresh; Replace… brings it back.

## 1.8.0

- API accounts: add an Anthropic or OpenAI organization with its Admin key to
  see the month's API spend next to your subscriptions. Each has a card with the
  month-to-date total (UTC month), daily bars and, if you set a monthly budget,
  a meter and a rounded-square gauge in the menu bar. Settings shows spend by
  day, tokens by model and, for OpenAI, cost by line item. Admin keys are kept
  in your login Keychain and sent only to the vendor that issued them.
- Budget alerts: API budgets have their own warning and critical thresholds in
  Settings › Alerts. Crossing one notifies you and adds a row to the attention
  drop, once per tier each month.
- Anthropic reports whole days only, so an Anthropic card's figures run
  through yesterday and say so.
- Settings: subscription and API accounts share one Accounts list, with Add
  Subscription Account and Add API Account under it. While Sort by weekly reset
  is off, drag accounts into any order; the popover and the menu bar then
  follow it.

## 1.7.0

- Cursor spend history: the Cursor card shows six small bars for recent billing
  cycles and how this cycle compares with your average; History has a Cursor
  section with up to 12 past cycles. Past cycles are read once from Cursor in
  the background; only totals are kept.
- A card's problem badge (for example "stale") opens that account's settings,
  like the STALE word in the header.
- An expired Cursor or Claude sign-in now asks you to sign in again instead of
  going stale.
- Ration no longer refreshes an account while its sign-in window is open, so a
  background refresh can't pull you off the login page.
- Alert thresholds: both fields of a row save together, a row saves about a
  second after you stop typing when nothing would change on screen, and a
  value that would be adjusted is marked (also for VoiceOver). Holiday labels
  and thresholds typed in a field that still has focus are saved when you quit.
- Claude warm-up: each account's Settings lists its recent warm-ups and whether
  Claude accepted or refused them, including refusals carried inside the reply.
- Cursor: a spend alert no longer fires twice when Cursor briefly reports an
  earlier invoice date.
- Settings › General › Diagnostics has a "Show test drop" button for checking
  where the attention drop appears.

## 1.6.0

- When the popover header says STALE or OFFLINE, hover it to see which
  accounts are not up to date and why. Click STALE to open Settings on the
  account that needs attention; click OFFLINE to refresh everything.
- An account that needs attention shows a "Needs attention" card at the top of
  its page in Settings, with what went wrong and what to do: Sign in again,
  Refresh now, or, when a provider changed its page, Check for updates and
  Report it. The card goes away once the account is healthy.
- A Cursor account whose sign-in expired now asks you to sign in again instead
  of refreshing forever and going stale.

## 1.5.0

- Billing-cycle utilisation is now an exact figure instead of a "≥" lower
  bound. For Claude it is the cycle's average weekly load (the average of what
  the weekly meter showed); for ChatGPT, whose windows restart at zero, it is
  the average peak each week reached. Time the Mac was asleep no longer skews
  it; it only lowers how much of the cycle was watched. Existing history keeps
  the old "≥" figure until enough new data is recorded, then switches once.
- The billing-cycle card now updates by itself: on new usage (at most once a
  minute), at midnight, when a new cycle starts, after a time-zone change and
  when the Mac wakes. Its calculation runs off the main thread.
- Quitting right after editing an account label or the quiet-hours grid no
  longer loses the change: Ration waits up to 2 seconds for the save. A second
  Quit while one is in progress joins it instead of skipping the save.
- ⌘Q in the popover no longer hangs while a sign-in or account cleanup is
  running.
- A refresh cancelled by removing or re-signing an account can no longer bring
  back a ghost entry or a wrong status badge, and background web views are torn
  down reliably.

## 1.4.0

- Ration now speaks French and Ukrainian, as well as English. Every window,
  notification and alert is translated; provider, plan and model names
  (Claude, ChatGPT, Cursor, Max 20x, Fable) and the 5H / WK tags stay as they
  are.
- Ration follows your macOS language by default. To pick one yourself, use
  Settings → General → Language; Ration applies it after a relaunch, and
  offers to relaunch right there.
- In Ukrainian, Ration draws its text in Manrope and JetBrains Mono, which
  have Cyrillic letters; English and French keep Space Grotesk and Space Mono.
- In French and Ukrainian, the Cursor spend alert fields take a comma as the
  decimal separator (12,50); a point still works.
- In English, Cursor dollar amounts in alerts are now written the same way in
  every region ($50), and VoiceOver reads the full window names in History.
- Settings now opens on General.
- English copy fixes: a reset that is due reads "resets now" (and "expires
  now", "resumes now") instead of "resets in now"; the History billing-cycle
  card says "Used 1 day", not "Used 1 days"; and VoiceOver says "Usage
  trending up" when your remaining allowance is falling, not "down".

## 1.3.0

- Which account next: when the account you're using reaches your warning
  threshold and another account from the same provider has clearly more
  room left, Ration says so — in the popover header ("Switch Claude to
  Personal · 85% of week left"), in that limit's notification, and in the
  alerts panel.
  Fable counts toward the choice only if you actually use it.
- Plans: Ration reads each account's plan (Claude Pro / Max 5x / Max 20x,
  ChatGPT Plus / Pro 5x / Pro 20x) and compares real remaining capacity, so
  25% of a 20x plan isn't mistaken for less room than 100% of a 5x plan. When
  the plan can't be read, Ration asks after sign-in, together with the billing
  day; both can be changed in the account's settings.
- Focus layout: switch between Standard and Focus from the popover header.
  Focus shows the subscription you're using as one big number, the other
  accounts in use, accounts that are nearly spent, and where to go next;
  click any account to see it up close.
- Feature switches: Settings → General → Features turns Resets, Switch
  suggestions, Claude warm-up and In-use detection on or off. All are on by
  default.
- Limit names (5H, WK, Fable) are shown as small tags everywhere, so a reset
  like "5H 22m" can't be misread; the popover header shows the Ration mark.

## 1.2.1

- Ration builds from source with Xcode 26.6 again. No change to how the app
  works.

## 1.2.0

- Light and dark themes. Settings → General → Appearance: System (default),
  Light or Dark. If your Mac is in light mode, Ration now opens light —
  pick Dark to keep the old look.
- Calmer colours: the neon cyan, gold and green are toned down, and every
  text colour now meets WCAG AA contrast in both themes.
- Larger text: every size Ration sets is 2 pt bigger. Native macOS controls
  in Settings keep the system size.
- ChatGPT has its own colour, OpenAI green. The "fine" usage colour is now a
  quiet slate, so no provider shares a colour with a status.
- The account you're using stands out in both themes.
- The popover header tells the truth about your data: LIVE when every account
  is current, STALE · N when some aren't, OFFLINE when none are.
- Notifications: if Ration has never asked for permission, it now offers
  Allow Notifications instead of pointing you at System Settings. Allowing or
  revoking notifications takes effect without restarting Ration.
- Keyboard: with the popover open, ⌘R refreshes, ⌘, opens Settings, ⌘Q quits
  and ⌘D dismisses the alerts panel.
- Accessibility: VoiceOver announces the alerts panel and reads durations and
  limit names in full; Increase Contrast strengthens lines and faint text;
  click a reset countdown to see the exact reset time.
- Settings: limit names and headers no longer wrap, threshold fields look
  editable, and the reset-expiry warning label fits.

## 1.1.0

- Usage-limit resets. Claude and Codex now give free resets; each account card
  shows how many you have and when the next one expires, and the account's
  settings list them all. Ration only shows resets — use them on the
  provider's usage page.
- Ration tells you (notification and menu-bar drop) when a new reset arrives,
  and again when one is about to expire. How early is set per provider in
  Settings → Alerts (1 day by default).
- Warm-up is now on by default for newly added Claude accounts. Existing
  accounts keep their setting; turn it off per account under Auto-start 5h
  window.
- While a Ration window is open (sign-in, Settings, History), Ration shows
  in the Dock and in Cmd-Tab, so you can switch to your mail for a sign-in
  link and come back. It goes back to menu-bar-only when you close it.

## 1.0.1

- A dismissed attention drop now comes back right at launch after a limit
  reset that happened while Ration was closed, even if you have not allowed
  notifications. Before, it stayed hidden until the first refresh.

## 1.0.0

First public release.

- Live usage meters for Claude (5-hour, weekly and Fable weekly on Max plans),
  ChatGPT / Codex (5-hour and weekly) and Cursor (usage-based spend for the
  current billing period), read from your own signed-in sessions.
- Menu-bar rings: one ring per account in the provider's colour, with a green
  dot on the account currently in use.
- Reset countdowns and a soonest-reset summary in the popover.
- Alerts at thresholds you choose, per provider and window, delivered as a
  notification, as an attention drop under the menu bar, or both. Fires once
  per crossing and re-arms when the window resets. Privacy mode keeps labels
  and exact usage out of notifications.
- Usage history with an all-accounts overlay, hour-of-day heatmap and
  burn-rate projection; billing-cycle utilisation since your renewal day.
- Several accounts per provider, grouped, with pause and resume, optional
  sort by soonest reset, and per-account labels.
- Claude warm-up: optionally start the 5-hour window the moment it resets,
  inhibited during quiet hours and holidays and when the weekly allowance is
  already spent.
- First-run setup guide, launch at login, ⌥⌘U to open the window anywhere.
- Universal build, Developer ID signed and notarized. Requires macOS 26.
