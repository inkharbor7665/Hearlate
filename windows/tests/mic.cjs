'use strict';
const assert = require('node:assert/strict');
const { MicLink } = require('../mic.js');

const fakeStream = () => {
  const track = { readyState: 'live', onended: null, stop: () => (track.readyState = 'ended') };
  return { track, getTracks: () => [track], getAudioTracks: () => [track] };
};
const unplug = (stream) => {
  stream.track.readyState = 'ended';
  stream.track.onended?.();
};
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

(async () => {
  const log = [];
  const opened = [];
  let gone = false;
  const link = new MicLink({
    waits: [5, 10],
    open: async () => {
      log.push('open');
      if (gone) throw Error('gone');
      opened.push(fakeStream());
      return opened.at(-1);
    },
    attach: () => log.push('attach'),
    onLost: () => log.push('lost'),
    onBack: (from, to) => {
      assert.ok(to >= from);
      log.push('back');
    },
  });

  await link.start();
  assert.deepEqual(log, ['open', 'attach']);
  assert.equal(link.lostAt, null);

  // 断开期间一直重试，只报一次；接上后回调一次
  gone = true;
  unplug(opened[0]);
  assert.ok(link.lostAt > 0);
  await sleep(60);
  assert.equal(log.filter((x) => x === 'lost').length, 1);
  assert.ok(log.filter((x) => x === 'open').length >= 3);
  gone = false;
  await sleep(40);
  assert.equal(log.at(-1), 'back');
  assert.equal(link.stream, opened[1]);
  assert.equal(link.lostAt, null);

  // 设备变化可以立刻重试；接着的时候调用不会重复开麦克风
  const count = opened.length;
  await link.retry();
  assert.equal(opened.length, count);

  // 停止以后不再重试，迟到的声音流要关掉
  let deliver;
  link.open = () => new Promise((done) => (deliver = done));
  unplug(opened.at(-1));
  await sleep(20);
  link.stop();
  const late = fakeStream();
  deliver(late);
  await sleep(20);
  assert.equal(late.track.readyState, 'ended');
  assert.equal(link.stream, null);

  // 第一次就打不开要报给调用方
  const broken = new MicLink({ open: async () => Promise.reject(Error('denied')), attach() {}, onLost() {}, onBack() {} });
  await assert.rejects(() => broken.start(), /denied/);
  console.log('PASS microphone reconnect: retry, back, stop, late stream');
})().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
