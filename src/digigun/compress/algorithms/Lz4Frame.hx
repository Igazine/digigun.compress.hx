package digigun.compress.algorithms;

import digigun.compress.ICompressor;
import digigun.compress.IStreamingDecoder;
import digigun.compress.IStreamingEncoder;
import digigun.compress.utils.ByteFormat;
import digigun.compress.utils.XxHash32;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;

/**
 * Standard LZ4 frame compressor/decompressor.
 *
 * The current encoder emits version 1 frames with independent blocks and
 * a declared content size, choosing compressed blocks only when they beat
 * raw storage. The decoder accepts both independent and dependent blocks
 * in regular LZ4 frames.
 */
@:allow(digigun.compress.algorithms.Lz4FrameStreamEncoder)
@:allow(digigun.compress.algorithms.Lz4FrameStreamDecoder)
class Lz4Frame implements ICompressor {
  private static inline var MAGIC: Int = 0x184D2204;
  private static inline var FLG_VERSION: Int = 0x40;
  private static inline var FLG_BLOCK_INDEPENDENCE: Int = 0x20;
  private static inline var FLG_BLOCK_CHECKSUM: Int = 0x10;
  private static inline var FLG_CONTENT_SIZE: Int = 0x08;
  private static inline var FLG_CONTENT_CHECKSUM: Int = 0x04;
  private static inline var FLG_DICT_ID: Int = 0x01;
  private static inline var BD_64KB: Int = 0x40;
  private static inline var END_MARK: Int = 0;
  private static inline var UNCOMPRESSED_BLOCK_FLAG: Int = 0x80000000;
  private static inline var MAX_BLOCK_SIZE: Int = 64 * 1024;
  private static inline var MIN_MATCH: Int = 4;
  private static inline var LAST_LITERALS: Int = 5;
  private static inline var MF_LIMIT: Int = 12;
  private static inline var HASH_LOG: Int = 12;
  private static inline var HASH_SIZE: Int = 1 << HASH_LOG;
  private static inline var HASH_MULTIPLIER: Int = 0x9E3779B1;

  public function new() {}

  public static function encode(data: Bytes): Bytes {
    return new Lz4Frame().compress(data);
  }

  public static function decode(data: Bytes): Bytes {
    return new Lz4Frame().decompress(data);
  }

  public function getName(): String {
    return "lz4-frame";
  }

  public function supportsStreaming(): Bool {
    return true;
  }

  public function createEncoder(): Null<IStreamingEncoder> {
    return new Lz4FrameStreamEncoder(this);
  }

  public function createDecoder(): Null<IStreamingDecoder> {
    return new Lz4FrameStreamDecoder(this);
  }

  public function compress(data: Bytes): Bytes {
    var buffer = new BytesBuffer();
    ByteFormat.writeUInt32LE(buffer, MAGIC);

    var descriptor = new BytesBuffer();
    descriptor.addByte(FLG_VERSION | FLG_BLOCK_INDEPENDENCE | FLG_CONTENT_SIZE);
    descriptor.addByte(BD_64KB);
    ByteFormat.writeUInt64LE(descriptor, data.length);

    var descriptorBytes = descriptor.getBytes();
    buffer.addBytes(descriptorBytes, 0, descriptorBytes.length);
    buffer.addByte((XxHash32.compute(descriptorBytes) >>> 8) & 0xFF);

    var offset = 0;
    while (offset < data.length) {
      var blockLength = data.length - offset;
      if (blockLength > MAX_BLOCK_SIZE) {
        blockLength = MAX_BLOCK_SIZE;
      }

      var compressedBlock = compressBlock(data, offset, blockLength);
      if (compressedBlock != null) {
        ByteFormat.writeUInt32LE(buffer, compressedBlock.length);
        buffer.addBytes(compressedBlock, 0, compressedBlock.length);
      } else {
        ByteFormat.writeUInt32LE(buffer, blockLength | UNCOMPRESSED_BLOCK_FLAG);
        buffer.addBytes(data, offset, blockLength);
      }

      offset += blockLength;
    }

    ByteFormat.writeUInt32LE(buffer, END_MARK);
    return buffer.getBytes();
  }

  public function decompress(data: Bytes): Bytes {
    if (data.length < 11) {
      throw "Invalid LZ4 frame: too short";
    }

    var output = new BytesBuffer();
    var position = 0;
    while (position < data.length) {
      var frame = decodeFrame(data, position);
      output.addBytes(frame.bytes, 0, frame.bytes.length);
      position = frame.nextOffset;
    }

    return output.getBytes();
  }

  private function decodeFrame(data: Bytes, frameOffset: Int): { bytes: Bytes, nextOffset: Int } {
    var position = frameOffset;
    if (ByteFormat.readUInt32LE(data, position) != MAGIC) {
      throw "Invalid LZ4 frame: bad magic";
    }
    position += 4;

    var flg = data.get(position++);
    var bd = data.get(position++);

    if ((flg & 0xC0) != FLG_VERSION) {
      throw "Invalid LZ4 frame: unsupported version";
    }
    if ((flg & 0x02) != 0) {
      throw "Invalid LZ4 frame: reserved flag set";
    }
    if ((flg & FLG_DICT_ID) != 0) {
      throw "Invalid LZ4 frame: dictionary IDs are not supported";
    }

    var maxBlockSize = decodeBlockMaxSize(bd);
    if (maxBlockSize <= 0) {
      throw "Invalid LZ4 frame: unsupported block size";
    }

    var descriptor = new BytesBuffer();
    descriptor.addByte(flg);
    descriptor.addByte(bd);

    var expectedContentSize = -1;
    if ((flg & FLG_CONTENT_SIZE) != 0) {
      if (position + 8 > data.length) {
        throw "Invalid LZ4 frame: truncated content size";
      }
      expectedContentSize = ByteFormat.readUInt64LEAsInt(data, position, "Invalid LZ4 frame: content size exceeds current implementation limit");
      for (i in 0...8) {
        descriptor.addByte(data.get(position + i));
      }
      position += 8;
    }

    if (position >= data.length) {
      throw "Invalid LZ4 frame: missing header checksum";
    }

    var descriptorBytes = descriptor.getBytes();
    var expectedHeaderChecksum = (XxHash32.compute(descriptorBytes) >>> 8) & 0xFF;
    var actualHeaderChecksum = data.get(position++);
    if (actualHeaderChecksum != expectedHeaderChecksum) {
      throw "Invalid LZ4 frame: header checksum mismatch";
    }

    var blockChecksumFlag = (flg & FLG_BLOCK_CHECKSUM) != 0;
    var contentChecksumFlag = (flg & FLG_CONTENT_CHECKSUM) != 0;
    var output = [];

    while (true) {
      if (position + 4 > data.length) {
        throw "Invalid LZ4 frame: truncated block header";
      }

      var blockHeader = ByteFormat.readUInt32LE(data, position);
      position += 4;
      if (blockHeader == END_MARK) {
        break;
      }

      var isRawBlock = (blockHeader & UNCOMPRESSED_BLOCK_FLAG) != 0;
      var blockLength = blockHeader & 0x7FFFFFFF;
      if (blockLength > maxBlockSize) {
        throw "Invalid LZ4 frame: block exceeds configured maximum";
      }
      if (position + blockLength > data.length) {
        throw "Invalid LZ4 frame: truncated block payload";
      }

      if (isRawBlock) {
        for (i in 0...blockLength) {
          output.push(data.get(position + i));
        }
      } else {
        decodeCompressedBlock(data, position, blockLength, output);
      }

      if (blockChecksumFlag) {
        if (position + blockLength + 4 > data.length) {
          throw "Invalid LZ4 frame: truncated block checksum";
        }
        var expectedBlockChecksum = ByteFormat.readUInt32LE(data, position + blockLength);
        var actualBlockChecksum = XxHash32.update(0, data, position, blockLength);
        if (actualBlockChecksum != expectedBlockChecksum) {
          throw "Invalid LZ4 frame: block checksum mismatch";
        }
        position += 4;
      }

      position += blockLength;
    }

    var result = toBytes(output);

    if (expectedContentSize >= 0 && result.length != expectedContentSize) {
      throw "Invalid LZ4 frame: content size mismatch";
    }

    if (contentChecksumFlag) {
      if (position + 4 > data.length) {
        throw "Invalid LZ4 frame: truncated content checksum";
      }
      var expectedContentChecksum = ByteFormat.readUInt32LE(data, position);
      var actualContentChecksum = XxHash32.compute(result);
      if (actualContentChecksum != expectedContentChecksum) {
        throw "Invalid LZ4 frame: content checksum mismatch";
      }
      position += 4;
    }

    return {
      bytes: result,
      nextOffset: position
    };
  }

  private function compressBlock(data: Bytes, offset: Int, length: Int): Null<Bytes> {
    if (length < 13) {
      return null;
    }

    var table = [];
    for (_ in 0...HASH_SIZE) {
      table.push(-1);
    }

    var output = new BytesBuffer();
    var anchor = offset;
    var position = offset;
    var end = offset + length;
    var matchLimit = end - MF_LIMIT;
    var matchEndLimit = end - LAST_LITERALS;

    while (position <= matchLimit) {
      var hash = hashSequence(ByteFormat.readUInt32LE(data, position));
      var matchPosition = table[hash];
      table[hash] = position;

      if (matchPosition < offset || position - matchPosition > 0xFFFF || !matchesAt(data, matchPosition, position)) {
        position++;
        continue;
      }

      var matchLength = MIN_MATCH;
      while (position + matchLength < matchEndLimit && data.get(matchPosition + matchLength) == data.get(position + matchLength)) {
        matchLength++;
      }

      encodeSequence(output, data, anchor, position - anchor, position - matchPosition, matchLength);

      var matchEnd = position + matchLength;
      var updatePosition = position + 1;
      while (updatePosition < matchEnd - 3) {
        table[hashSequence(ByteFormat.readUInt32LE(data, updatePosition))] = updatePosition;
        updatePosition++;
      }

      position = matchEnd;
      anchor = position;
    }

    encodeLastLiterals(output, data, anchor, end - anchor);
    var result = output.getBytes();
    return result.length < length ? result : null;
  }

  private function decodeCompressedBlock(data: Bytes, offset: Int, length: Int, output: Array<Int>): Void {
    var position = offset;
    var end = offset + length;

    while (position < end) {
      var token = data.get(position++);
      var literalLength = token >>> 4;
      if (literalLength == 15) {
        while (true) {
          if (position >= end) {
            throw "Invalid LZ4 block: truncated literal length";
          }
          var value = data.get(position++);
          literalLength += value;
          if (value != 255) {
            break;
          }
        }
      }

      if (position + literalLength > end) {
        throw "Invalid LZ4 block: literal run exceeds block";
      }

      for (i in 0...literalLength) {
        output.push(data.get(position + i));
      }
      position += literalLength;

      if (position == end) {
        return;
      }

      if (position + 2 > end) {
        throw "Invalid LZ4 block: truncated match offset";
      }

      var matchOffset = data.get(position) | (data.get(position + 1) << 8);
      position += 2;
      if (matchOffset <= 0 || matchOffset > output.length) {
        throw "Invalid LZ4 block: match offset out of range";
      }

      var matchLength = token & 0x0F;
      if (matchLength == 15) {
        while (true) {
          if (position >= end) {
            throw "Invalid LZ4 block: truncated match length";
          }
          var value = data.get(position++);
          matchLength += value;
          if (value != 255) {
            break;
          }
        }
      }
      matchLength += MIN_MATCH;

      var copyStart = output.length - matchOffset;
      for (i in 0...matchLength) {
        output.push(output[copyStart + i]);
      }
    }
  }

  private static function encodeSequence(buffer: BytesBuffer, data: Bytes, literalOffset: Int, literalLength: Int, matchOffset: Int, matchLength: Int): Void {
    var literalNibble = literalLength < 15 ? literalLength : 15;
    var matchNibbleValue = matchLength - MIN_MATCH;
    var matchNibble = matchNibbleValue < 15 ? matchNibbleValue : 15;
    buffer.addByte((literalNibble << 4) | matchNibble);
    writeLengthExtension(buffer, literalLength - literalNibble, literalNibble == 15);
    if (literalLength > 0) {
      buffer.addBytes(data, literalOffset, literalLength);
    }
    buffer.addByte(matchOffset & 0xFF);
    buffer.addByte((matchOffset >>> 8) & 0xFF);
    writeLengthExtension(buffer, matchNibbleValue - matchNibble, matchNibble == 15);
  }

  private static function encodeLastLiterals(buffer: BytesBuffer, data: Bytes, literalOffset: Int, literalLength: Int): Void {
    var literalNibble = literalLength < 15 ? literalLength : 15;
    buffer.addByte(literalNibble << 4);
    writeLengthExtension(buffer, literalLength - literalNibble, literalNibble == 15);
    if (literalLength > 0) {
      buffer.addBytes(data, literalOffset, literalLength);
    }
  }

  private static function writeLengthExtension(buffer: BytesBuffer, extraLength: Int, forceTerminator: Bool): Void {
    var remaining = extraLength;
    if (forceTerminator && remaining == 0) {
      buffer.addByte(0);
      return;
    }
    while (remaining >= 255) {
      buffer.addByte(255);
      remaining -= 255;
    }
    if (remaining > 0 || forceTerminator) {
      buffer.addByte(remaining);
    }
  }

  private static inline function matchesAt(data: Bytes, left: Int, right: Int): Bool {
    return data.get(left) == data.get(right)
      && data.get(left + 1) == data.get(right + 1)
      && data.get(left + 2) == data.get(right + 2)
      && data.get(left + 3) == data.get(right + 3);
  }

  private static inline function hashSequence(sequence: Int): Int {
    return (sequence * HASH_MULTIPLIER) >>> (32 - HASH_LOG);
  }

  private static function decodeBlockMaxSize(bd: Int): Int {
    return switch ((bd >>> 4) & 0x07) {
      case 4: 64 * 1024;
      case 5: 256 * 1024;
      case 6: 1024 * 1024;
      case 7: 4 * 1024 * 1024;
      default: -1;
    };
  }

  private static function toBytes(values: Array<Int>): Bytes {
    return ByteFormat.fromArray(values);
  }
}
