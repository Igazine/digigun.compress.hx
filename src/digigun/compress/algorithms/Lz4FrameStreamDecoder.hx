package digigun.compress.algorithms;

import digigun.compress.IStreamingDecoder;
import digigun.compress.utils.ByteFormat;
import digigun.compress.utils.XxHash32;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;

class Lz4FrameStreamDecoder implements IStreamingDecoder {
  private static inline var STATE_HEADER: Int = 0;
  private static inline var STATE_BLOCK_HEADER: Int = 1;
  private static inline var STATE_BLOCK_DATA: Int = 2;
  private static inline var STATE_CONTENT_CHECKSUM: Int = 3;
  private static inline var STATE_DONE: Int = 4;

  private var owner: Lz4Frame;
  private var pending: Array<Int>;
  private var readPos: Int;
  private var state: Int;
  private var blockChecksumFlag: Bool;
  private var contentChecksumFlag: Bool;
  private var expectedContentSize: Int;
  private var maxBlockSize: Int;
  private var currentBlockIsRaw: Bool;
  private var currentBlockLength: Int;
  private var history: Array<Int>;
  private var finished: Bool;

  public function new(owner: Lz4Frame) {
    this.owner = owner;
    pending = [];
    readPos = 0;
    state = STATE_HEADER;
    blockChecksumFlag = false;
    contentChecksumFlag = false;
    expectedContentSize = -1;
    maxBlockSize = 0;
    currentBlockIsRaw = false;
    currentBlockLength = 0;
    history = [];
    finished = false;
  }

  public function write(data: Bytes): Bytes {
    ensureOpen();
    appendPending(data);
    return processAvailable();
  }

  public function finish(): Bytes {
    ensureOpen();
    var output = processAvailable();
    if (state != STATE_DONE) {
      throw "Invalid LZ4 frame: truncated stream";
    }
    finished = true;
    compactAll();
    return output;
  }

  public function isFinished(): Bool {
    return finished;
  }

  private function processAvailable(): Bytes {
    var emitted = new BytesBuffer();

    while (true) {
      switch (state) {
        case STATE_HEADER:
          if (!tryReadHeader()) {
            break;
          }
        case STATE_BLOCK_HEADER:
          if (!tryReadBlockHeader()) {
            break;
          }
        case STATE_BLOCK_DATA:
          if (!tryReadBlockData(emitted)) {
            break;
          }
        case STATE_CONTENT_CHECKSUM:
          if (!tryReadContentChecksum()) {
            break;
          }
        case STATE_DONE:
          if (remainingBytes() > 0) {
            resetFrameState();
            continue;
          }
          compactIfNeeded();
          return emitted.getBytes();
      }
    }

    compactIfNeeded();
    return emitted.getBytes();
  }

  private function tryReadHeader(): Bool {
    if (remainingBytes() < 7) {
      return false;
    }
    if (readUInt32LE(readPos) != Lz4Frame.MAGIC) {
      throw "Invalid LZ4 frame: bad magic";
    }

    var flg = pending[readPos + 4];
    var bd = pending[readPos + 5];
    if ((flg & 0xC0) != Lz4Frame.FLG_VERSION) {
      throw "Invalid LZ4 frame: unsupported version";
    }
    if ((flg & 0x02) != 0) {
      throw "Invalid LZ4 frame: reserved flag set";
    }
    if ((flg & Lz4Frame.FLG_DICT_ID) != 0) {
      throw "Invalid LZ4 frame: dictionary IDs are not supported";
    }

    var headerLength = 7;
    if ((flg & Lz4Frame.FLG_CONTENT_SIZE) != 0) {
      headerLength += 8;
    }
    if (remainingBytes() < headerLength) {
      return false;
    }

    maxBlockSize = Lz4Frame.decodeBlockMaxSize(bd);
    if (maxBlockSize <= 0) {
      throw "Invalid LZ4 frame: unsupported block size";
    }

    var descriptor = new BytesBuffer();
    descriptor.addByte(flg);
    descriptor.addByte(bd);

    var position = readPos + 6;
    expectedContentSize = -1;
    if ((flg & Lz4Frame.FLG_CONTENT_SIZE) != 0) {
      expectedContentSize = ByteFormat.readUInt64LEAsInt(bytesAt(readPos), 6, "Invalid LZ4 frame: content size exceeds current implementation limit");
      for (i in 0...8) {
        descriptor.addByte(pending[position + i]);
      }
      position += 8;
    }

    var descriptorBytes = descriptor.getBytes();
    var expectedHeaderChecksum = (XxHash32.compute(descriptorBytes) >>> 8) & 0xFF;
    var actualHeaderChecksum = pending[position];
    if (actualHeaderChecksum != expectedHeaderChecksum) {
      throw "Invalid LZ4 frame: header checksum mismatch";
    }

    blockChecksumFlag = (flg & Lz4Frame.FLG_BLOCK_CHECKSUM) != 0;
    contentChecksumFlag = (flg & Lz4Frame.FLG_CONTENT_CHECKSUM) != 0;
    readPos = position + 1;
    state = STATE_BLOCK_HEADER;
    return true;
  }

  private function tryReadBlockHeader(): Bool {
    if (remainingBytes() < 4) {
      return false;
    }

    var blockHeader = readUInt32LE(readPos);
    readPos += 4;
    if (blockHeader == 0) {
      state = contentChecksumFlag ? STATE_CONTENT_CHECKSUM : STATE_DONE;
      return true;
    }

    currentBlockIsRaw = (blockHeader & Lz4Frame.UNCOMPRESSED_BLOCK_FLAG) != 0;
    currentBlockLength = blockHeader & 0x7FFFFFFF;
    if (currentBlockLength > maxBlockSize) {
      throw "Invalid LZ4 frame: block exceeds configured maximum";
    }
    state = STATE_BLOCK_DATA;
    return true;
  }

  private function tryReadBlockData(output: BytesBuffer): Bool {
    var required = currentBlockLength + (blockChecksumFlag ? 4 : 0);
    if (remainingBytes() < required) {
      return false;
    }

    var block = ByteFormat.slice(bytesAt(readPos), 0, currentBlockLength);
    if (currentBlockIsRaw) {
      for (i in 0...block.length) {
        emitByte(block.get(i), output);
      }
    } else {
      var start = history.length;
      owner.decodeCompressedBlock(block, 0, block.length, history);
      for (i in start...history.length) {
        output.addByte(history[i] & 0xFF);
      }
    }

    if (blockChecksumFlag) {
      var expectedBlockChecksum = readUInt32LE(readPos + currentBlockLength);
      var actualBlockChecksum = XxHash32.update(0, block, 0, block.length);
      if (actualBlockChecksum != expectedBlockChecksum) {
        throw "Invalid LZ4 frame: block checksum mismatch";
      }
    }

    readPos += required;
    state = STATE_BLOCK_HEADER;
    return true;
  }

  private function tryReadContentChecksum(): Bool {
    if (remainingBytes() < 4) {
      return false;
    }

    var expectedChecksum = readUInt32LE(readPos);
    var actualChecksum = XxHash32.compute(ByteFormat.fromArray(history));
    if (actualChecksum != expectedChecksum) {
      throw "Invalid LZ4 frame: content checksum mismatch";
    }

    readPos += 4;
    state = STATE_DONE;

    if (expectedContentSize >= 0 && history.length != expectedContentSize) {
      throw "Invalid LZ4 frame: content size mismatch";
    }

    return true;
  }

  private function emitByte(value: Int, output: BytesBuffer): Void {
    var normalized = value & 0xFF;
    history.push(normalized);
    output.addByte(normalized);
  }

  private function appendPending(data: Bytes): Void {
    for (i in 0...data.length) {
      pending.push(data.get(i));
    }
  }

  private function remainingBytes(): Int {
    return pending.length - readPos;
  }

  private function readUInt32LE(offset: Int): Int {
    return pending[offset]
      | (pending[offset + 1] << 8)
      | (pending[offset + 2] << 16)
      | (pending[offset + 3] << 24);
  }

  private function bytesAt(offset: Int): Bytes {
    return ByteFormat.fromArray(pending.slice(offset, pending.length));
  }

  private function compactIfNeeded(): Void {
    if (readPos < 4096) {
      return;
    }
    pending.splice(0, readPos);
    readPos = 0;
  }

  private function compactAll(): Void {
    pending = [];
    readPos = 0;
  }

  private function resetFrameState(): Void {
    state = STATE_HEADER;
    blockChecksumFlag = false;
    contentChecksumFlag = false;
    expectedContentSize = -1;
    maxBlockSize = 0;
    currentBlockIsRaw = false;
    currentBlockLength = 0;
    history = [];
  }

  private function ensureOpen(): Void {
    if (finished) {
      throw "Streaming LZ4 decoder already finished";
    }
  }
}
