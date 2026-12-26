// The guided questions, in order. The browser renders these and the server
// scores against the same ids, so this file is the single source of truth.

export const QUESTIONS = [
  {
    id: 'budget', type: 'money', title: 'What is the most you want to spend?',
    help: 'The price of the car itself, in dollars. You can change this later and watch the shortlist move.',
    default: 35000, min: 10000, max: 80000, step: 1000,
  },
  {
    id: 'budgetFlex', type: 'choice', title: 'How firm is that number?',
    options: [
      { value: 'firm', label: 'Firm', hint: 'Do not show me anything over it.' },
      { value: 'stretch', label: 'Could stretch a little', hint: 'Up to about 10% over for the right car.' },
    ],
    default: 'firm',
  },
  {
    id: 'powertrain', type: 'choice', title: 'Electric, or open to a hybrid?',
    help: 'A hybrid has a petrol engine and never needs plugging in. It is the fallback if charging turns out to be a hassle.',
    options: [
      { value: 'ev', label: 'Electric only' },
      { value: 'ev-pref', label: 'Electric preferred', hint: 'Show me a few hybrids as well.' },
      { value: 'open', label: 'Not sure yet', hint: 'Show me both and help me decide.' },
    ],
    default: 'ev-pref',
  },
  {
    id: 'charging', type: 'choice', title: 'Where would you charge?',
    help: 'With street parking you usually cannot run a cable across the footpath without council approval, so most people in your position rely on public chargers.',
    options: [
      { value: 'public', label: 'Public chargers only' },
      { value: 'home-kerb', label: 'Maybe from home', hint: 'My council allows a kerbside cable cover or similar, and I can usually park out front.' },
      { value: 'elsewhere', label: 'At work or family', hint: 'There is a charger I can use regularly somewhere I already go.' },
    ],
    default: 'public',
  },
  {
    id: 'publicNearby', type: 'choice', title: 'Is there a public charger near home?',
    help: 'Check the PlugShare map for your street before answering. Kerbside posts and supermarket car parks both count.',
    link: { label: 'Open the PlugShare map', url: 'https://www.plugshare.com/' },
    options: [
      { value: 'walk', label: 'Yes, within a 10 minute walk' },
      { value: 'drive', label: 'Yes, a short drive away', hint: 'For example at the shops I already go to.' },
      { value: 'unsure', label: 'I have not checked yet' },
      { value: 'none', label: 'No, nothing handy' },
    ],
    default: 'unsure',
  },
  {
    id: 'parking', type: 'choice', title: 'How do you usually park at home?',
    help: 'This decides which side of the car the charge port should be on.',
    options: [
      { value: 'left', label: 'Parallel, kerb on the passenger side', hint: 'A normal two-way street.' },
      { value: 'either', label: 'Parallel, either side', hint: 'A one-way street or wherever there is a gap.' },
      { value: 'nose', label: 'Nose-in or angle parking' },
    ],
    default: 'left',
  },
  {
    id: 'parkTight', type: 'choice', title: 'How tight is parking on your street?',
    options: [
      { value: 'tight', label: 'Tight', hint: 'Small gaps, narrow street. Every centimetre counts.' },
      { value: 'normal', label: 'Manageable' },
    ],
    default: 'tight',
  },
  {
    id: 'size', type: 'choice', title: 'Compared with your old Kona, how big can the car be?',
    help: 'The Kona was about 4.2 m long.',
    options: [
      { value: 'same', label: 'About the same', hint: 'Up to about 4.3 m.' },
      { value: 'bit', label: 'A bit bigger is fine', hint: 'Up to about 4.5 m, a hand-span or two longer.' },
      { value: 'any', label: 'Size is not a worry' },
    ],
    default: 'bit',
  },
  {
    id: 'weeklyKm', type: 'choice', title: 'How far do you drive in a normal week?',
    help: 'A guess is fine. School runs, shops and a weekend outing in inner Melbourne is often under 150 km.',
    options: [
      { value: 75, label: 'Under 100 km' },
      { value: 175, label: '100 to 250 km' },
      { value: 375, label: '250 to 500 km' },
      { value: 600, label: 'More than 500 km' },
    ],
    default: 175,
  },
  {
    id: 'trips', type: 'choice', title: 'How often do you drive more than 200 km in a day?',
    options: [
      { value: 'rarely', label: 'Rarely', hint: 'Once or twice a year.' },
      { value: 'sometimes', label: 'Every couple of months' },
      { value: 'often', label: 'Monthly or more' },
    ],
    default: 'rarely',
  },
  {
    id: 'rearFacing', type: 'choice', title: 'Will the children be in rear-facing seats?',
    help: 'Rear-facing seats and capsules take up much more room front-to-back than forward-facing seats or boosters.',
    options: [
      { value: 'both', label: 'Both, for a while yet' },
      { value: 'one', label: 'One of them' },
      { value: 'none', label: 'No, both face forward or use boosters' },
    ],
    default: 'one',
  },
  {
    id: 'pram', type: 'choice', title: 'What has to fit in the boot?',
    options: [
      { value: 'big', label: 'A full-size pram', hint: 'Plus shopping.' },
      { value: 'compact', label: 'A compact stroller' },
      { value: 'none', label: 'No pram' },
    ],
    default: 'compact',
  },
  {
    id: 'maxAge', type: 'choice', title: 'How old can the car be?',
    options: [
      { value: 2, label: 'Near new', hint: 'Up to 2 years old.' },
      { value: 4, label: 'Up to 4 years old' },
      { value: 7, label: 'Up to 7 years old' },
      { value: 99, label: 'Age does not matter' },
    ],
    default: 4,
  },
  {
    id: 'postcode', type: 'text', title: 'What is your postcode?',
    help: 'Used to find dealers and listings near you.',
    placeholder: '3000', pattern: '^\\d{4}$', default: '3000',
  },
  {
    id: 'notes', type: 'longtext', title: 'Anything else that matters to you?',
    help: 'Optional. For example: a brand you love or will not touch, a feature you need, or how you felt about the Kona.',
    default: '', optional: true,
  },
];

export function defaultAnswers() {
  return Object.fromEntries(QUESTIONS.map((q) => [q.id, q.default]));
}

// Keep only known ids with valid values, so stored answers are always usable.
export function cleanAnswers(input) {
  const out = defaultAnswers();
  if (!input || typeof input !== 'object') return out;
  for (const q of QUESTIONS) {
    const v = input[q.id];
    if (v === undefined || v === null) continue;
    if (q.type === 'choice') {
      const hit = q.options.find((o) => String(o.value) === String(v));
      if (hit) out[q.id] = hit.value;
    } else if (q.type === 'money') {
      const n = Math.round(Number(v));
      if (Number.isFinite(n)) out[q.id] = Math.min(q.max, Math.max(q.min, n));
    } else if (q.type === 'text') {
      const s = String(v).trim();
      if (new RegExp(q.pattern).test(s)) out[q.id] = s;
    } else if (q.type === 'longtext') {
      out[q.id] = String(v).slice(0, 1000);
    }
  }
  return out;
}
