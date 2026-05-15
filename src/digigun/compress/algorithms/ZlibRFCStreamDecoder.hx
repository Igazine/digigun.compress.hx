package digigun.compress.algorithms;

import digigun.compress.IStreamingDecoder;
import digigun.compress.utils.ByteFormat;
import haxe.crypto.Adler32;
import haxe.io.Bytes;

class ZlibRFCStreamDecoder implements IStreamingDecoder {
  private var deflateDecoder: DeflateRFCStreamDecoder;
  private var headerBuffer: Array<Int>;
  private var trailerBuffer: Array<Int>;
  private var headerParsed: Bool;
  private var checksum: Adler32;
  private var finished: Bool;

  public function new(deflateDecoder: DeflateRFCStreamDecoder) {
    this.deflateDecoder = deflateDecoder;
    headerBuffer = [];
    trailerBuffer = [];
    headerParsed = false;
    checksum = new Adler32();
    finished = false;
  }

  public function write(data: Bytes): Bytes {
    ensureOpen();
    var output = Bytes.alloc(0);
    var offset = 0;

    if (!headerParsed) {
      while (offset < data.length && headerBuffer.length < 2) {
        headerBuffer.push(data.get(offset));
        offset++;
      }
      if (headerBuffer.length < 2) {
        return output;
      }
      validateHeader();
      headerParsed = true;
    }

    if (!deflateDecoder.isFinished()) {
      output = deflateDecoder.write(ByteFormat.slice(data, offset, data.length - offset));
      updateChecksum(output);
      if (deflateDecoder.isFinished()) {
        appendBytes(trailerBuffer, deflateDecoder.getUnreadInput());
      }
    } else if (offset < data.length) {
      appendSlice(trailerBuffer, data, offset, data.length - offset);
    }

    return output;
  }

  public function finish(): Bytes {
    ensureOpen();
    if (!headerParsed) {
      throw "Invalid zlib stream: too short";
    }

    var output = Bytes.alloc(0);
    if (!deflateDecoder.isFinished()) {
      output = deflateDecoder.finish();
      updateChecksum(output);
      appendBytes(trailerBuffer, deflateDecoder.getUnreadInput());
    }

    if (trailerBuffer.length != 4) {
      throw trailerBuffer.length < 4 ? "Invalid zlib stream: truncated trailer" : "Invalid zlib stream: unexpected trailing data";
    }

    var expected = ByteFormat.readUInt32BEFromArray(trailerBuffer, 0);
    if (checksum.get() != expected) {
      throw "Invalid zlib stream: Adler-32 mismatch";
    }

    finished = true;
    return output;
  }

  public function isFinished(): Bool {
    return finished;
  }

  private function validateHeader(): Void {
    var cmf = headerBuffer[0];
    var flg = headerBuffer[1];

    if ((cmf & 0x0F) != 8) {
      throw "Invalid zlib stream: unsupported compression method";
    }
    if ((cmf >> 4) > 7) {
      throw "Invalid zlib stream: invalid window size";
    }
    if (((cmf << 8) | flg) % 31 != 0) {
      throw "Invalid zlib stream: header check failed";
    }
    if ((flg & 0x20) != 0) {
      throw "Invalid zlib stream: preset dictionary not supported";
    }
  }

  private function updateChecksum(data: Bytes): Void {
    checksum.update(data, 0, data.length);
  }

  private function ensureOpen(): Void {
    if (finished) {
      throw "Streaming zlib decoder already finished";
    }
  }

  private static function appendBytes(target: Array<Int>, bytes: Bytes): Void {
    for (i in 0...bytes.length) {
      target.push(bytes.get(i));
    }
  }

  private static function appendSlice(target: Array<Int>, bytes: Bytes, offset: Int, length: Int): Void {
    for (i in 0...length) {
      target.push(bytes.get(offset + i));
    }
  }
}
