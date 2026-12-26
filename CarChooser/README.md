# Car Chooser

A small web app that walks one person through choosing a used car: a few
questions, a ranked shortlist, which model years to look for, what to test
drive, and help finding and checking cars for sale.

It is built for someone in inner Melbourne with two young children, street
parking and a preference for an electric car, so it pays particular attention
to car size, back-seat room and which side the charge port is on.

## How it works

1. **Log in** with a single passcode.
2. **Answer 15 questions**, one per screen: budget, charging, parking, size,
   driving, child seats, boot, age of car, postcode.
3. **Shortlist.** Twenty candidate cars (`server/cars.js`) are filtered and
   scored by plain rules (`server/scoring.js`). Each car shows why it fits,
   what to watch for, the years that fit the budget, and roughly how many days
   it would go between charges.
4. **Each car** has a charge-port diagram, notes on what changed year to year,
   how a used one differs from the one in showrooms, and search buttons.
5. **Test drives.** What to drive at a dealer and a checklist to take along.
6. **Found cars.** Paste an ad to save it, track it and get it assessed.

### Searching for cars

carsales, RedBook and Facebook Marketplace have no public search API and block
automated readers, so the app does not search them itself. It builds links
that open each site with the search filled in (`server/links.js`):

| Site | What the link sets | Set by hand |
| --- | --- | --- |
| carsales | make, model, Victoria, fuel, maximum price | year range |
| Facebook Marketplace | keywords, maximum price, year range | nothing |
| RedBook | make and model | year and version |
| Google | used cars at dealers near her postcode | nothing |

For an ad she has found, she pastes the link or the text and the AI assesses it.

### The AI parts

With an Anthropic API key set, four features appear: an honest summary of how
a car would suit her, a year-by-year buying guide, a dealer stock search, and
the ad check. The last three search the web. Answers are saved, so reopening a
car costs nothing. Without a key the rest of the app works unchanged.

## Run it locally

```bash
cd CarChooser
```

```bash
npm install
```

```bash
APP_PASSCODE=letmein npm start
```

Then open http://localhost:8080. Add `ANTHROPIC_API_KEY=...` in front of the
last command to try the AI features. `npm test` runs the scoring tests.

## Deploy to Fly.io

Run these from the `CarChooser` folder. Pick your own app name and use it in
`fly.toml` and below.

```bash
fly apps create my-car-chooser
```

```bash
fly volumes create car_chooser_data --size 1 --region syd --app my-car-chooser
```

```bash
fly secrets set APP_PASSCODE='choose-a-passcode' SESSION_SECRET="$(openssl rand -hex 32)" ANTHROPIC_API_KEY='sk-ant-...' --app my-car-chooser
```

```bash
fly deploy --app my-car-chooser
```

To switch the AI features off later, delete the key in the Anthropic console
and run `fly secrets unset ANTHROPIC_API_KEY`.

### Settings

| Variable | Needed | Purpose |
| --- | --- | --- |
| `APP_PASSCODE` | yes | The passcode she logs in with. |
| `SESSION_SECRET` | recommended | Signs the login cookie. Changing it logs everyone out. |
| `ANTHROPIC_API_KEY` | no | Turns on the AI features. |
| `CLAUDE_MODEL` | no | Which Claude model to use. |
| `OWNER_NAME` | no | Who she is told to ask when the AI key stops working. |
| `DATA_DIR` | no | Where `state.json` is kept. `/data` on Fly. |

## Keeping the car data honest

`server/cars.js` was compiled by hand and checked against Australian sources
in December 2026. Charge port positions and sale years were confirmed for
every car. Prices are rough asking ranges and will drift; the app says so and
points to RedBook. Back-seat ratings are a judgement, which is why the app
keeps telling her to try her own child seats.
