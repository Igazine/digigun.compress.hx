package digigun.compress.algorithms;

import digigun.compress.ICompressor;
import digigun.compress.IStreamingDecoder;
import digigun.compress.IStreamingEncoder;
import digigun.compress.utils.ByteFormat;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;

/**
 * Pure-Haxe Snappy raw block compressor/decompressor.
 *
 * This implements the Snappy byte-stream format, not a framed/container format.
 */
class Snappy implements ICompressor {
  private static inline var LITERAL: Int = 0;
  private static inline var COPY_1: Int = 1;
  private static inline var COPY_2: Int = 2;
  private static inline var COPY_4: Int = 3;
  private static inline var MIN_MATCH: Int = 4;
  private static inline var HASH_SHIFT: Int = 20;
  private static inline var HASH_SIZE: Int = 1 << 12;
  private static inline var MAX_COPY_1_OFFSET: Int = 2047;

  public function new() {}

  public static function encode(data: Bytes): Bytes {
    return new Snappy().compress(data);
  }

  public static function decode(data: Bytes): Bytes {
    return new Snappy().decompress(data);
  }

  public function getName(): String {
    return "snappy";
  }

  public function supportsStreaming(): Bool {
    return false;
  }

  public function createEncoder(): Null<IStreamingEncoder> {
    return null;
  }

  public function createDecoder(): Null<IStreamingDecoder> {
    return null;
  }

  public function compress(data: Bytes): Bytes {
    var buffer = new BytesBuffer();
    writeVarint(buffer, data.length);

    if (data.length == 0) {
      return buffer.getBytes();
    }

    var table = [];
    for (_ in 0...HASH_SIZE) {
      table.push(-1);
    }

    var nextEmit = 0;
    var position = 0;
    var inputEnd = data.length;
    var matchLimit = inputEnd - MIN_MATCH;

    while (position <= matchLimit) {
      var sequence = ByteFormat.readUInt32LE(data, position);
      var hash = hashSequence(sequence);
      var candidate = table[hash];
      table[hash] = position;

      if (candidate < 0 || position - candidate > 0x7FFFFFFF || !matchesAt(data, candidate, position, inputEnd)) {
        position++;
        continue;
      }

      emitLiteral(buffer, data, nextEmit, position - nextEmit);

      var matchLength = MIN_MATCH;
      while (position + matchLength < inputEnd && data.get(candidate + matchLength) == data.get(position + matchLength)) {
        matchLength++;
      }

      emitCopy(buffer, position - candidate, matchLength);
      position += matchLength;
      nextEmit = position;

      if (position <= matchLimit) {
        table[hashSequence(ByteFormat.readUInt32LE(data, position - 1))] = position - 1;
      }
    }

    emitLiteral(buffer, data, nextEmit, inputEnd - nextEmit);
    return buffer.getBytes();
  }

  public function decompress(data: Bytes): Bytes {
    var offset = 0;
    var preamble = readVarint(data, offset);
    var expectedLength = preamble.value;
    offset = preamble.nextOffset;

    var output = [];
    while (offset < data.length) {
      var tag = data.get(offset++);
      var type = tag & 0x03;

      switch (type) {
        case LITERAL:
          var literal = decodeLiteralLength(data, offset, tag >>> 2);
          offset = literal.nextOffset;
          if (offset + literal.length > data.length) {
            throw "Invalid Snappy stream: truncated literal";
          }
          for (i in 0...literal.length) {
            output.push(data.get(offset + i));
          }
          offset += literal.length;
        case COPY_1:
          if (offset >= data.length) {
            throw "Invalid Snappy stream: truncated copy";
          }
          var copyLength1 = 4 + ((tag >>> 2) & 0x07);
          var copyOffset1 = (((tag >>> 5) & 0x07) << 8) | data.get(offset++);
          copyFromHistory(output, copyOffset1, copyLength1);
        case COPY_2:
          if (offset + 2 > data.length) {
            throw "Invalid Snappy stream: truncated copy";
          }
          var copyLength2 = 1 + (tag >>> 2);
          var copyOffset2 = data.get(offset) | (data.get(offset + 1) << 8);
          offset += 2;
          copyFromHistory(output, copyOffset2, copyLength2);
        case COPY_4:
          if (offset + 4 > data.length) {
            throw "Invalid Snappy stream: truncated copy";
          }
          var copyLength4 = 1 + (tag >>> 2);
          var copyOffset4 = ByteFormat.readUInt32LE(data, offset);
          offset += 4;
          copyFromHistory(output, copyOffset4, copyLength4);
      }
    }

    if (output.length != expectedLength) {
      throw "Invalid Snappy stream: length mismatch";
    }

    return ByteFormat.fromArray(output);
  }

  private static function emitLiteral(buffer: BytesBuffer, data: Bytes, offset: Int, length: Int): Void {
    if (length <= 0) {
      return;
    }

    if (length < 60) {
      buffer.addByte(((length - 1) << 2) | LITERAL);
    } else {
      var lengthMinusOne = length - 1;
      var lengthBytes = bytesNeeded(lengthMinusOne);
      buffer.addByte(((59 + lengthBytes) << 2) | LITERAL);
      for (i in 0...lengthBytes) {
        buffer.addByte((lengthMinusOne >>> (8 * i)) & 0xFF);
      }
    }

    buffer.addBytes(data, offset, length);
  }

  private static function emitCopy(buffer: BytesBuffer, offset: Int, length: Int): Void {
    var remaining = length;
    while (remaining > 0) {
      var chunk = remaining > 64 ? 64 : remaining;

      if (offset <= MAX_COPY_1_OFFSET && chunk >= 4 && chunk <= 11) {
        var lengthBits = chunk - 4;
        buffer.addByte(((offset >>> 8) << 5) | (lengthBits << 2) | COPY_1);
        buffer.addByte(offset & 0xFF);
      } else if (offset <= 0xFFFF) {
        buffer.addByte(((chunk - 1) << 2) | COPY_2);
        buffer.addByte(offset & 0xFF);
        buffer.addByte((offset >>> 8) & 0xFF);
      } else {
        buffer.addByte(((chunk - 1) << 2) | COPY_4);
        buffer.addByte(offset & 0xFF);
        buffer.addByte((offset >>> 8) & 0xFF);
        buffer.addByte((offset >>> 16) & 0xFF);
        buffer.addByte((offset >>> 24) & 0xFF);
      }

      remaining -= chunk;
    }
  }

  private static function copyFromHistory(output: Array<Int>, offset: Int, length: Int): Void {
    if (offset <= 0 || offset > output.length) {
      throw "Invalid Snappy stream: invalid copy offset";
    }

    var start = output.length - offset;
    for (i in 0...length) {
      output.push(output[start + i]);
    }
  }

  private static function decodeLiteralLength(data: Bytes, offset: Int, tagLength: Int): { length: Int, nextOffset: Int } {
    if (tagLength < 60) {
      return { length: tagLength + 1, nextOffset: offset };
    }

    var lengthBytes = tagLength - 59;
    if (offset + lengthBytes > data.length) {
      throw "Invalid Snappy stream: truncated literal length";
    }

    var value = 0;
    for (i in 0...lengthBytes) {
      value |= data.get(offset + i) << (8 * i);
    }
    return {
      length: value + 1,
      nextOffset: offset + lengthBytes
    };
  }

  private static function writeVarint(buffer: BytesBuffer, value: Int): Void {
    var current = value;
    while (current >= 0x80) {
      buffer.addByte((current & 0x7F) | 0x80);
      current >>>= 7;
    }
    buffer.addByte(current & 0x7F);
  }

  private static function readVarint(data: Bytes, offset: Int): { value: Int, nextOffset: Int } {
    var result = 0;
    var shift = 0;
    var position = offset;

    while (position < data.length && shift <= 28) {
      var current = data.get(position++);
      result |= (current & 0x7F) << shift;
      if ((current & 0x80) == 0) {
        return { value: result, nextOffset: position };
      }
      shift += 7;
    }

    throw "Invalid Snappy stream: truncated or invalid preamble";
  }

  private static inline function matchesAt(data: Bytes, left: Int, right: Int, limit: Int): Bool {
    return left >= 0
      && right >= 0
      && left + MIN_MATCH <= limit
      && right + MIN_MATCH <= limit
      && data.get(left) == data.get(right)
      && data.get(left + 1) == data.get(right + 1)
      && data.get(left + 2) == data.get(right + 2)
      && data.get(left + 3) == data.get(right + 3);
  }

  private static inline function hashSequence(sequence: Int): Int {
    return (sequence * 0x1E35A7BD) >>> HASH_SHIFT;
  }

  private static function bytesNeeded(value: Int): Int {
    if ((value >>> 8) == 0) {
      return 1;
    }
    if ((value >>> 16) == 0) {
      return 2;
    }
    if ((value >>> 24) == 0) {
      return 3;
    }
    return 4;
  }
}
