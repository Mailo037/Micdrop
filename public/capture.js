// Mono PCM16. Keep fractional sample position across render quanta.
class Capture extends AudioWorkletProcessor {
  constructor({ processorOptions: { rate } }) {
    super();
    this.step = sampleRate / rate;
    this.pos = 0;
    this.size = Math.round(rate / 100);
    this.packet = new Int16Array(this.size);
    this.i = 0;
    this.previous = 0;
  }
  process([input]) {
    const samples = input[0];
    if (!samples) return true;
    while (this.pos < samples.length) {
      const j = Math.floor(this.pos),
        frac = this.pos - j;
      const a = j ? samples[j - 1] : this.previous;
      this.packet[this.i++] =
        Math.max(-1, Math.min(1, a + (samples[j] - a) * frac)) * 32767;
      if (this.i === this.size) {
        this.port.postMessage(this.packet.buffer, [this.packet.buffer]);
        this.packet = new Int16Array(this.size);
        this.i = 0;
      }
      this.pos += this.step;
    }
    this.pos -= samples.length;
    this.previous = samples.at(-1);
    return true;
  }
}
registerProcessor("capture", Capture);
