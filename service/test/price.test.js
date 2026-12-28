import test from 'node:test'
import assert from 'node:assert/strict'
import { priceOf } from '../src/money.js'

const diff = (file, n) => `diff --git a/${file} b/${file}\n--- a/${file}\n+++ b/${file}\n@@ -0,0 +1,${n} @@\n${'+x\n'.repeat(n)}`

test('a fix costs by the lines it changes outside tests', () => {
  assert.equal(priceOf(diff('src/a.js', 30)), 300)
  assert.equal(priceOf(diff('src/a.js', 31)), 800)
  assert.equal(priceOf(diff('src/a.js', 200)), 800)
  assert.equal(priceOf(diff('src/a.js', 201)), 2000)
  for (const t of ['test/a.js', 'src/a.test.js', 'Tests/ATests.swift', 'pkg/test_a.py']) assert.equal(priceOf(diff(t, 500) + diff('src/a.js', 2)), 300, t)
  assert.equal(priceOf(diff('src/latest.js', 31)), 800)
})
