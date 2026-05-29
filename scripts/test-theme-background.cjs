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
