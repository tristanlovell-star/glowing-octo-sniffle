// One user, one small JSON file. On Fly this lives on a volume at /data.

import fs from 'node:fs';
import path from 'node:path';
import { defaultAnswers, cleanAnswers } from './questions.js';

const DATA_DIR = process.env.DATA_DIR || path.join(process.cwd(), 'data');
const FILE = path.join(DATA_DIR, 'state.json');

const blank = () => ({ answers: defaultAnswers(), finished: false, listings: [], ai: {} });

let state = null;

export function load() {
  if (state) return state;
  try {
    const raw = JSON.parse(fs.readFileSync(FILE, 'utf8'));
    state = { ...blank(), ...raw, answers: cleanAnswers(raw.answers) };
  } catch (err) {
    if (err.code !== 'ENOENT') console.error('Could not read saved data, starting fresh:', err.message);
    state = blank();
  }
  return state;
}

export function save() {
  fs.mkdirSync(DATA_DIR, { recursive: true });
  const tmp = `${FILE}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(state, null, 2));
  fs.renameSync(tmp, FILE);
}

export function reset() {
  state = blank();
  save();
  return state;
}
