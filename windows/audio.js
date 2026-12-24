class Capture extends AudioWorkletProcessor {
  constructor() {
    super();
    this.b = new Int16Array(3200);
    this.n = 0;
    this.stopped = false;
    this.port.onmessage = () => {
      this.stopped = true;
      this.flush();
      this.port.postMessage(null);
    };
  }
  flush() {
    if (!this.n) return;
    const bytes = this.b.slice(0, this.n).buffer;
    this.port.postMessage(bytes, [bytes]);
    this.n = 0;
  }
  process(inputs, outputs) {
    if (this.stopped) return false;
    const len = outputs[0][0].length;
    for (let i = 0; i < len; i++) {
      for (const input of inputs) {
        let val = 0;
        for (const channel of input) val += channel[i];
        val /= Math.max(1, input.length);
        this.b[this.n++] = Math.max(-32768, Math.min(32767, Math.round(val * 32767)));
      }
      if (this.n >= this.b.length) this.flush();
    }
    return true;
  }
}
registerProcessor('capture', Capture);
