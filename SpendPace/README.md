# Spend Pace

An iPhone widget that shows how the pay month is tracking, using your
[PocketSmith](https://www.pocketsmith.com) data.

The month starts when pay lands. From day one the widget has already set aside
every bill you've forecast, so the number it shows is what you can still spend
without going over the month's target, alongside the days left until the next
pay.

**The widget only ever shows percentages.** Your monthly target is 100% and
everything else is a share of it. Dollar amounts are only in the app, behind
Face ID.

## What you get

| Where | Sizes | Shows |
| --- | --- | --- |
| Home Screen | Small | % left to spend, days left, % a day, a bar of the month, pace |
| Home Screen | Medium | The same, plus spent / bills to come / left, the last update time and a refresh button |
| Lock Screen | Circular, Rectangular, Inline | % left and days left |
| App | — | The same view in percentages; Face ID reveals dollar amounts, each bill, where the money has gone and the latest transactions |

The bar is the whole month: dark grey is what has been spent, light grey is
held for bills and planned one-offs still to come, and the colour is what's left. The tick marks
where the grey should have reached by today at an even pace. Grey short of the
tick is good; grey past it means you're spending ahead of pace.

| Colour | Means |
| --- | --- |
| Green | On or ahead of pace |
| Orange | A little behind pace (up to 5% of the target) |
| Red | More than 5% behind pace, or over budget |

## How the numbers are worked out

```
left to spend = target − spent so far − forecast bills still to come − planned one-offs still to come
per day       = left to spend ÷ days until the next pay day
```

- **Target (100%)** is the pay that actually landed this month, or a fixed
  amount if you prefer (Settings › Monthly spend target).
- **The month** runs from the day pay lands to the day before the next pay is
  due. It resets the moment a matching pay transaction appears, as long as
  that's within a week of the due day, so an early pay works and a mid-month
  bonus doesn't restart the month. If no pay is found, the due day is used.
- **Forecast bills** are the events on your PocketSmith calendar whose category
  is marked as a **bill**. Budgets for everyday categories (groceries, eating
  out) are not bills: that's the spending the widget is pacing.
- **Paying a bill doesn't change what's left.** The payment moves from "bills
  to come" to "spent". A payment counts towards a bill when it's in the bill's
  category or a subcategory of it. If a bill costs more than forecast, the
  extra comes out of what's left; if it costs less, the difference is released
  once the bill's date has passed. A bill that's past its date with nothing
  paid stays set aside.
- **Planned one-offs** are extras you add yourself in the app (**Add a planned
  spend**): what it's for, a rough cost and a rough date, such as a term's dance
  fees or extra Christmas presents. Each is set aside, like a bill, in the pay
  month its date falls in, up to and including that day. After that the real
  purchase is in "spent" instead. If you pay early, swipe right on it and tap
  **Paid** so it isn't counted twice. One dated after the next pay day waits
  for that pay month. They are **shared**: each is saved to PocketSmith as a
  one-off forecast event in a category called **Planned one-offs** (made the
  first time you add one), so every phone signed in with the same developer key
  shows the same list, and they appear on the PocketSmith calendar too. This is
  the only thing the app ever writes to PocketSmith.
- **Spent so far** is every purchase since pay landed, in your bank, credit
  card and cash accounts, **including pending transactions**. Refunds in an
  expense category reduce it.
- **Not counted:** transfers between your accounts (including credit card
  payments where only one side is flagged as a transfer in PocketSmith),
  income, deposits with no category, and loan, mortgage and investment
  accounts. You can change which accounts count, and leave out whole
  categories, in Settings.

For the widget to be right, your recurring bills need to be on the PocketSmith
calendar in a category with **Bill** switched on.

## Privacy

- The widget and Lock Screen show percentages only.
- In the app, dollar amounts, payees and settings need Face ID (or Touch ID, or
  your passcode). They hide again as soon as you leave the app.
- Your PocketSmith key, your settings and the last set of numbers are stored
  only in the iPhone's Keychain. Nothing is written anywhere else.
- The app talks only to `api.pocketsmith.com`. It only reads, with one exception:
  planned one-offs you add are saved there so they can be shared.
- This repository contains no financial data.

## Setting it up

1. In PocketSmith on the web go to **Settings → Security & connections →
   Manage developer keys**, create a key and copy it.
2. Open Spend Pace, paste the key and tap **Connect**. The app looks for a
   regular monthly salary and uses it as the pay-day trigger.
3. Tap ⚙️ to check the settings: the target, the day pay is due, which
   transaction is your pay, which accounts count, and any categories to leave
   out.
4. Add the widget: touch and hold the Home Screen → **Edit** → **Add Widget** →
   **Spend Pace**. For the Lock Screen, touch and hold it → **Customise**.

## How fresh is it?

The widget asks for new data every 15 minutes. iOS decides how often a widget
may really refresh (each gets a daily budget), so expect anywhere from every 15
minutes to about once an hour. To update straight away, tap ↻ on the medium
widget or open the app.

The other limit is PocketSmith: a transaction appears once your bank feed
delivers it. Pending card transactions are counted as soon as PocketSmith has
them. The days left and the pace roll over at midnight even without new data.

## Building it

You need a Mac with **Xcode 15 or later** and an iPhone on **iOS 17+**.

```sh
brew install xcodegen
cd SpendPace
xcodegen generate
open SpendPace.xcodeproj
```

In `project.yml`, change `BASE_BUNDLE_ID` to something unique (e.g.
`com.yourname.spendpace`) and run `xcodegen generate` again. In Xcode, pick
your **Team** for both targets under **Signing & Capabilities**, then run the
**SpendPace** scheme on your phone.

The app and widget share the Keychain through the *Keychain Sharing*
capability, which is already set up in `project.yml` and needs nothing
registered with Apple.

### TestFlight from GitHub (no Mac needed)

This uses the same App Store Connect key as the other apps in this repo (see
"TestFlight from GitHub" in the [main README](../README.md)).

1. Register a bundle ID on
   [developer.apple.com](https://developer.apple.com/account/resources/identifiers/list)
   (e.g. `com.yourname.spendpace`) and create an app record for it in
   [App Store Connect](https://appstoreconnect.apple.com/apps).
2. In the repo's **Settings → Secrets and variables → Actions → Variables**, add
   `SPENDPACE_BUNDLE_ID` with that bundle ID.
3. Run **Actions → Spend Pace TestFlight → Run workflow**.

## Checking the numbers without building anything

`Tools/spend_check.py` is a dependency-free Python version of the same maths:

```sh
export POCKETSMITH_KEY=your-developer-key
python3 Tools/spend_check.py --pay-match "Salary from" --amounts
```

Leave off `--amounts` to see percentages only, as the widget shows them.

The Swift version is unit-tested: `swift test` in this folder runs the tests
for the budget maths (on a Mac or Linux, no Xcode needed).

## Layout

| Folder | What's in it |
| --- | --- |
| `Core/` | Pay period, budget maths and the PocketSmith client. Plain Swift, unit-tested. |
| `Shared/` | Keychain storage and the SwiftUI pieces used by both the app and the widget. |
| `Widget/` | The Home Screen and Lock Screen widgets. |
| `App/` | The app: setup, the Face ID view and settings. |
| `Tests/` | Unit tests for `Core/`. |
