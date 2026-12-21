import { inspectCommit } from './check.mjs';

try {
  const result = await inspectCommit(process.argv.slice(2), process.env.SUBZERODEV_ARTIFACT_POLICY);
  console.log(JSON.stringify(result));
} catch (error) {
  console.error(String(error.message).replace(/[\x00-\x1f\x7f]/g, ' '));
  process.exitCode = 1;
}
