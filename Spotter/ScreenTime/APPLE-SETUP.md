# Apple developer account setup for the screen time coach

Only the Apple Developer **Account Holder** can do these. Nothing here affects the Spotter builds
already on TestFlight or the family install page.

## Identifiers

| What | Identifier | Status |
|---|---|---|
| Spotter app | `com.tristanlovell.spotter` | exists |
| Spotter watch app | `com.tristanlovell.spotter.watchkitapp` | exists, no change |
| Activity monitor extension | `com.tristanlovell.spotter.monitor` | new |
| Shield configuration extension | `com.tristanlovell.spotter.shield` | new |
| Shield action extension | `com.tristanlovell.spotter.shieldaction` | new |
| Activity report extension | `com.tristanlovell.spotter.report` | new |
| App Group | `group.com.tristanlovell.spotter` | new |

## 1. Register the App Group

developer.apple.com → Account → Certificates, Identifiers & Profiles → Identifiers → **+** →
**App Groups**. Description `Spotter`, identifier `group.com.tristanlovell.spotter`.

## 2. Register the four extension IDs

Identifiers → **+** → **App IDs** → **App**. Explicit bundle ID, one for each "new" row above.
On each, tick:

- **App Groups**, then Configure → select `group.com.tristanlovell.spotter`
- **Family Controls (Development)**

## 3. Add capabilities to the existing Spotter app ID

Open `com.tristanlovell.spotter` and tick:

- **App Groups** → Configure → `group.com.tristanlovell.spotter`
- **Family Controls (Development)**
- Under **HealthKit** (already on): the nested **Background Delivery** option, if the portal shows
  it. (It didn't; Xcode handles it.) Apple documents this as an Xcode capability toggle that adds the
  `com.apple.developer.healthkit.background-delivery` entitlement; no request to Apple is needed.
  If Xcode later says the profile lacks it, let Xcode regenerate the profile.

Saving these makes Apple regenerate Spotter's provisioning profiles. The GitHub builds use automatic
signing, so they pick up the new ones by themselves.

## 4. Request Family Controls (Distribution)

Needed before anything with Screen Time can go to TestFlight or the kids' install page. Apple says the
Account Holder must request it, and to "submit the same request" for each Screen Time extension.

Form: https://developer.apple.com/contact/request/family-controls-distribution
(or Certificates, Identifiers & Profiles → the **Capability Requests** tab on each identifier).

**Status, 23 Dec 2026:** steps 1 to 5 are done. The form turned out to be one team-level request with
no bundle ID or wording field, so it went in once. When Apple replies, check that Family Controls
(Distribution) can be switched on for all five identifiers, and ask for any that are missing.

If Apple asks what the app does, suggested wording:

> Spotter is a family health app used by parents and their children. We are adding a screen time
> coach for the children in a Family Sharing group. With a parent's approval on the child's device
> (Family Controls authorization for a child), the app lets the parent sort apps into groups, measures
> time in those groups with Device Activity, prompts the child to take a break at a sensible moment,
> suggests an activity, and shields entertainment apps only as a backstop until a break has been
> taken, at bedtime, or at a daily ceiling set by the parent. Parents manage the settings behind a
> PIN and from their own phone. App and website identities stay on the child's device as opaque
> tokens; only group totals leave the device. This bundle ID is [the main app / the Device Activity
> Monitor extension / the Shield Configuration extension / the Shield Action extension / the Device
> Activity Report extension] of that feature. Distribution is to our own family through TestFlight
> and ad hoc installs.

Approval is reported to take days to weeks. The spike does not wait for it: development builds
installed from Xcode work with the Development capability alone.

## 5. The iOS 26.4 "App and Website Usage" capability (optional, for spike question 3)

What Apple documents:

- Entitlement `com.apple.developer.family-controls.app-and-website-usage`, iOS and iPadOS 26.4+.
- It lets an app with the `approvedWithDataAccess` status read usage directly, including real bundle
  identifiers and website domains, through `DeviceActivityData.activityData(filteredBy:using:)`.
- Developers can test it in any region, but for customer installs it only works on devices in the EU
  signed in with an EU Apple Account; elsewhere it throws an error.

What Apple does not say on the pages read: whether it works for a child authorization, and whether it
needs its own request. So for a family in Australia this is at best a development-only tool, and the
spike only tests it to see what the data looks like.

If **Family Controls App and Website Usage** appears in the capability list for
`com.tristanlovell.spotter`, tick it. If it isn't listed, leave it and say so.

## 6. Before a build can go to the family

Apple approved Family Controls (Distribution) for the team on 23 December 2026. Two things remain,
both in the developer portal or GitHub, not in code:

1. **Switch on Family Controls (Distribution) for each of the five identifiers** (the app and the
   four extensions): Certificates, Identifiers & Profiles → Identifiers → open each one → tick
   Family Controls → choose Distribution if asked → Save. Without it the TestFlight and install
   builds fail at the export step with a provisioning error.
2. **Add the iPads to the install device list** (the `SPOTTER_DEVICES` GitHub secret, one device
   per line, same format as the phones). The install build registers them with Apple.

The usage-data capability from step 5 is not used by version 1 and can be left as it is.

## What to send back

- "Done" for steps 1–4, and whether step 5's capability was listed.
- The iOS or iPadOS version on each device you'll test with (your iPhone, each child's iPhone, iPads).
- Whether each child's Apple Account is a child (under 18) in your Family Sharing group.
