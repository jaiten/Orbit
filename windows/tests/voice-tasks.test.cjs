const test = require("node:test");
const assert = require("node:assert/strict");
const voice = require("../ui/voice-tasks.js");
const { cases } = require("../../shared/test-cases/voice-tasks.json");

for (const c of cases)
  test(`voice: ${c.name}`, () => {
    assert.deepEqual(
      voice.split(c.transcript, c.categories).map((t) => [t.text, t.category]),
      c.expect,
    );
  });
