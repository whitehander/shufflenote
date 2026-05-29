const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const loadThemeBackgroundModule = () => {
  const filePath = path.join(__dirname, '..', 'src', 'theme', 'background.ts');
  const source = fs.readFileSync(filePath, 'utf8');
  const { outputText } = ts.transpileModule(source, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2020,
    },
    fileName: filePath,
  });

  const module = { exports: {} };
  const load = new Function('exports', 'module', outputText);
  load(module.exports, module);
  return module.exports;
};

test('theme background uses the selected light app background color', () => {
  const { createThemeColors } = loadThemeBackgroundModule();

  const colors = createThemeColors('light', {
    lightBackground: '#ecfeff',
    darkBackground: '#111827',
  });

  assert.equal(colors.background, '#ecfeff');
  assert.equal(colors.card, '#ffffff');
  assert.equal(colors.text, '#0f172a');
});

test('theme background uses the selected dark app background color', () => {
  const { createThemeColors } = loadThemeBackgroundModule();

  const colors = createThemeColors('dark', {
    lightBackground: '#ecfeff',
    darkBackground: '#111827',
  });

  assert.equal(colors.background, '#111827');
  assert.equal(colors.card, '#1f2937');
  assert.equal(colors.text, '#f8fafc');
});

test('light theme sidebar colors follow the selected app background tone', () => {
  const { createThemeColors } = loadThemeBackgroundModule();

  const colors = createThemeColors('light', {
    lightBackground: '#ecfeff',
    darkBackground: '#111827',
  });

  assert.match(colors.sidebarBackground, /^#[0-9a-f]{6}$/);
  assert.match(colors.sidebarItemActiveBackground, /^#[0-9a-f]{6}$/);
  assert.notEqual(colors.sidebarBackground, '#111827');
  assert.notEqual(colors.sidebarItemActiveBackground, '#2563eb');
  assert.equal(colors.sidebarTextActive, '#ffffff');
});

test('dark theme sidebar colors follow the selected app background tone', () => {
  const { createThemeColors } = loadThemeBackgroundModule();

  const colors = createThemeColors('dark', {
    lightBackground: '#ffffff',
    darkBackground: '#7f1d1d',
  });

  assert.match(colors.sidebarBackground, /^#[0-9a-f]{6}$/);
  assert.match(colors.sidebarItemActiveBackground, /^#[0-9a-f]{6}$/);
  assert.notEqual(colors.sidebarBackground, '#020617');
  assert.notEqual(colors.sidebarItemActiveBackground, '#2563eb');
  assert.equal(colors.sidebarTextActive, '#ffffff');
});

test('settings option labels are configured to stay on one line', () => {
  const filePath = path.join(__dirname, '..', 'src', 'features', 'settings', 'screens', 'SettingsScreen.tsx');
  const source = fs.readFileSync(filePath, 'utf8');

  assert.match(source, /numberOfLines=\{1\}/);
  assert.match(source, /adjustsFontSizeToFit/);
  assert.match(source, /minimumFontScale=\{0\.78\}/);
});
