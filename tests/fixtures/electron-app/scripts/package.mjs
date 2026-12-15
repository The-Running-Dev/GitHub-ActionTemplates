// Stands in for electron-builder: writes the files it would for the current platform into out/,
// including the update metadata Windows and Linux read.
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';

const { version } = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
const metadata = { win32: 'latest.yml', linux: 'latest-linux.yml' };
const installer = { win32: 'exe', linux: 'AppImage', darwin: 'dmg' };

mkdirSync('out', { recursive: true });
writeFileSync(`out/Fixture-${version}.${installer[process.platform]}`, `package ${version}\n`);
if (metadata[process.platform]) writeFileSync(`out/${metadata[process.platform]}`, `version: ${version}\npath: Fixture-${version}\n`);
console.log(`Packaged Fixture ${version} for ${process.platform}`);
