// Le nœud reçoit du mono. Sa sortie reste silencieuse pour éviter tout retour.
class TinyCapture extends AudioWorkletProcessor {
  constructor() {
    super();
    this.block = new Float32Array(2048);
    this.used = 0;
    this.done = false;
    this.port.onmessage = ({ data }) => {
      if (data !== 'stop' || this.done) return;
      this.done = true;
      if (this.used) this.send(this.block.subarray(0, this.used));
      this.port.postMessage('done');
    };
  }

  send(block) {
    this.port.postMessage(block, [block.buffer]);
  }

  process(inputs) {
    if (this.done) return false;
    const input = inputs[0][0];
    if (!input) return true;
    for (let i = 0; i < input.length; i++) {
      this.block[this.used++] = input[i];
      if (this.used === this.block.length) {
        this.send(this.block);
        this.block = new Float32Array(2048);
        this.used = 0;
      }
    }
    return true;
  }
}

registerProcessor('tiny-capture', TinyCapture);
