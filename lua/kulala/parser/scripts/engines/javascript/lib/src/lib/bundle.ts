import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// The directory of the script that runs this bundle. The engine writes each request script beside its data files.
export const BUNDLE_DIR: string = path.dirname(fileURLToPath(import.meta.url));

export const readJsonFile = (filePath: string): unknown => {
  const text = fs.readFileSync(filePath, { encoding: 'utf8' });
  const parsed: unknown = JSON.parse(text);
  return parsed;
};
