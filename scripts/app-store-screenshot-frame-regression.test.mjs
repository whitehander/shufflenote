#!/usr/bin/env node
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const source = readFileSync(new URL('./generate-app-store-screenshots.swift', import.meta.url), 'utf8');

assert.match(source, /render-ios-device-frame\.swift/);
assert.match(source, /app-store-screenshots\/scripts/);
assert.match(source, /--screen-width/);
assert.match(source, /iPhone 17 Pro/);

console.log('app-store screenshot frame regression passed');
