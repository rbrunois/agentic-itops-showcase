import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { dirname, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
const repo = resolve(root, '..', '..');
const read = path => readFileSync(resolve(root, path), 'utf8');

function files(directory) {
  return readdirSync(directory, { withFileTypes: true })
    .filter(entry => !['out', '__pycache__', 'node_modules'].includes(entry.name))
    .flatMap(entry => entry.isDirectory() ? files(resolve(directory, entry.name)) : [resolve(directory, entry.name)]);
}

test('AAP project templates resolve from the nested showcase repository root', () => {
  const config = read('demo/aap/configure-aap.yml');
  const prefix = config.match(/^    project_path: (.+)$/m)?.[1];
  assert.ok(prefix, 'AAP needs an explicit repository-relative project path');
  const playbooks = [...config.matchAll(/^        playbook: (aap\/playbooks\/.+\.yml)$/gm)].map(match => match[1]);
  assert.ok(playbooks.length > 0, 'No job-template playbooks were checked');
  assert.match(config, /playbook: "\{\{ project_path \}\}\/\{\{ item\.playbook \}\}"/);
  for (const playbook of playbooks) {
    const path = resolve(repo, prefix, playbook);
    assert.ok(existsSync(path), `Missing project playbook: ${playbook}`);
    for (const match of readFileSync(path, 'utf8').matchAll(/\{\{ playbook_dir \}\}\/([^"\r\n]+)/g)) {
      assert.ok(existsSync(resolve(dirname(path), match[1])), `Missing playbook dependency: ${match[1]}`);
    }
  }
});

test('all relocated Markdown links remain inside the showcase and resolve', () => {
  for (const path of files(root).filter(path => path.endsWith('.md'))) {
    const text = readFileSync(path, 'utf8').replace(/```[\s\S]*?```|~~~[\s\S]*?~~~/g, '');
    for (const match of text.matchAll(/!?\[[^\]]*\]\(([^)]+)\)/g)) {
      const target = match[1].replace(/^<|>$/g, '').split('#')[0];
      if (!target || /^(https?:|mailto:)/.test(target)) continue;
      const resolved = resolve(dirname(path), decodeURIComponent(target));
      assert.ok(!relative(repo, resolved).startsWith('..'), `${path}: link escapes repository`);
      assert.ok(existsSync(resolved), `${path}: broken link ${target}`);
    }
  }
});

test('NORMAL deletion stays approval-gated and bypass tools remain denied', () => {
  const policy = JSON.parse(read('sre-agent-assets/tool-permissions.json')).permissions;
  assert.ok(policy.ask.includes('aap-normal-changes_job_templates_launch_create'));
  assert.ok(!policy.allow.some(tool => tool.startsWith('aap-normal-changes_')));
  for (const tool of ['jobs_relaunch_create', 'schedules_create', 'ad_hoc_commands_create']) {
    assert.ok(policy.deny.includes(`aap-normal-changes_${tool}`), `Missing NORMAL denial: ${tool}`);
  }
});

test('published assets and instructions contain no literal environment IDs or local paths', () => {
  const presentation = ['assets', 'aap-assets', 'sre-agent-assets', 'demo/docs']
    .flatMap(folder => files(resolve(root, folder)))
    .filter(path => !path.endsWith('.png'));
  presentation.push(resolve(root, 'README.md'));
  for (const path of presentation) {
    const text = readFileSync(path, 'utf8');
    assert.doesNotMatch(text, /\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b/i, `${path}: literal identity`);
    assert.doesNotMatch(text, /onmicrosoft\.com|[A-Za-z]:[\\/]Users[\\/]|\/Users\/[^/]+/i, `${path}: personal environment`);
  }
});
