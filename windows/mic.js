'use strict';
// 会中麦克风断了（拔耳机、换设备）就重新接，直到接上或者停止录音。规则和 Mac 的 MicCapture 一致。
// 录音的两条声道由同一个采集节点写，断开期间麦克风那路自动补静音，时间轴不会错位。

class MicLink {
  constructor({ open, attach, onLost, onBack, waits = [500, 1000, 2000, 5000] }) {
    this.open = open;
    this.attach = attach;
    this.onLost = onLost;
    this.onBack = onBack;
    this.waits = waits;
    this.stream = null;
    this.lostAt = null; // 什么时候断的（毫秒），接着的时候为空
    this.round = 0; // 停止以后，排着的重试和迟到的声音流都不算数
    this.tries = 0;
    this.opening = false;
    this.timer = null;
  }

  // 第一次接不上就报错，由调用方决定怎么说。
  async start() {
    const round = this.round;
    const stream = await this.open();
    if (round !== this.round) return MicLink.release(stream);
    this.use(stream);
  }

  use(stream) {
    const track = stream.getAudioTracks()[0];
    this.stream = stream;
    this.attach(stream);
    track.onended = () => {
      if (this.stream === stream) this.lose();
    };
    if (track.readyState === 'ended') this.lose();
  }

  lose() {
    MicLink.release(this.stream);
    this.stream = null;
    this.tries = 0;
    if (this.lostAt == null) {
      this.lostAt = Date.now();
      this.onLost();
    }
    this.schedule();
  }

  schedule() {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => this.retry(), this.waits[Math.min(this.tries, this.waits.length - 1)]);
  }

  // 系统说设备有变化时也会直接调用，不用等到下一次重试。
  async retry() {
    if (this.lostAt == null || this.stream || this.opening) return;
    const round = this.round;
    clearTimeout(this.timer);
    this.opening = true;
    let stream = null;
    try {
      stream = await this.open();
    } catch {}
    this.opening = false;
    if (round !== this.round) return MicLink.release(stream);
    if (stream?.getAudioTracks()[0]?.readyState !== 'live') {
      MicLink.release(stream);
      this.tries += 1;
      return this.schedule();
    }
    const from = this.lostAt;
    this.lostAt = null;
    this.use(stream);
    this.onBack(from, Date.now());
  }

  stop() {
    this.round += 1;
    clearTimeout(this.timer);
    MicLink.release(this.stream);
    this.stream = null;
    this.lostAt = null;
  }

  static release(stream) {
    for (const track of stream?.getTracks() || []) {
      track.onended = null;
      track.stop();
    }
  }
}

if (typeof module !== 'undefined') module.exports = { MicLink };
