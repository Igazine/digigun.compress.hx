package digigun.compress.algorithms;

import digigun.compress.IStreamingEncoder;
import digigun.compress.utils.ByteFormat;
import digigun.compress.utils.XxHash32;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;

class Lz4FrameStreamEncoder implements IStreamingEncoder {
  private var owner: Lz4Frame;
  private var headerWritten: Bool;
  private var finished: Bool;

  public function new(owner: Lz4Frame) {
    this.owner = owner;
    headerWritten = false;
    finished = false;
  }

  public function write(data: Bytes): Bytes {
    ensureOpen();
    if (data.length == 0) {
      return Bytes.alloc(0);
    }

    var buffer = new BytesBuffer();
    writeHeader(buffer);
    appendBlocks(buffer, data);
    return buffer.getBytes();
  }

  public function flush(): Bytes {
    ensureOpen();
    return Bytes.alloc(0);
  }

  public function finish(): Bytes {
    if (finished) {
      return Bytes.alloc(0);
    }

    var buffer = new BytesBuffer();
    writeHeader(buffer);
    ByteFormat.writeUInt32LE(buffer, 0);
    finished = true;
    return buffer.getBytes();
  }

  public function isFinished(): Bool {
    return finished;
  }

  private function writeHeader(buffer: BytesBuffer): Void {
    if (headerWritten) {
      return;
    }

    ByteFormat.writeUInt32LE(buffer, Lz4Frame.MAGIC);
    var descriptor = new BytesBuffer();
    descriptor.addByte(Lz4Frame.FLG_VERSION | Lz4Frame.FLG_BLOCK_INDEPENDENCE);
    descriptor.addByte(Lz4Frame.BD_64KB);

    var descriptorBytes = descriptor.getBytes();
    buffer.addBytes(descriptorBytes, 0, descriptorBytes.length);
    buffer.addByte((XxHash32.compute(descriptorBytes) >>> 8) & 0xFF);
    headerWritten = true;
  }

  private function appendBlocks(buffer: BytesBuffer, data: Bytes): Void {
    var offset = 0;
    while (offset < data.length) {
      var blockLength = data.length - offset;
      if (blockLength > Lz4Frame.MAX_BLOCK_SIZE) {
        blockLength = Lz4Frame.MAX_BLOCK_SIZE;
      }

      var compressedBlock = owner.compressBlock(data, offset, blockLength);
      if (compressedBlock != null) {
        ByteFormat.writeUInt32LE(buffer, compressedBlock.length);
        buffer.addBytes(compressedBlock, 0, compressedBlock.length);
      } else {
        ByteFormat.writeUInt32LE(buffer, blockLength | Lz4Frame.UNCOMPRESSED_BLOCK_FLAG);
        buffer.addBytes(data, offset, blockLength);
      }

      offset += blockLength;
    }
  }

  private function ensureOpen(): Void {
    if (finished) {
      throw "Streaming LZ4 encoder already finished";
    }
  }
}
