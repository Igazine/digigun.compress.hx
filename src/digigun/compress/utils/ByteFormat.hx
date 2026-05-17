package digigun.compress.utils;

import haxe.Int64;
import haxe.io.Bytes;
import haxe.io.BytesBuffer;

/**
 * Shared byte/endian helpers for codec implementations.
 */
class ByteFormat {
  public static function slice(data: Bytes, offset: Int, length: Int): Bytes {
    var result = Bytes.alloc(length);
    for (i in 0...length) {
      result.set(i, data.get(offset + i));
    }
    return result;
  }

  public static function fromArray(values: Array<Int>): Bytes {
    var result = Bytes.alloc(values.length);
    for (i in 0...values.length) {
      result.set(i, values[i] & 0xFF);
    }
    return result;
  }

  public static inline function readUInt32LE(data: Bytes, offset: Int): Int {
    return data.get(offset)
      | (data.get(offset + 1) << 8)
      | (data.get(offset + 2) << 16)
      | (data.get(offset + 3) << 24);
  }

  public static inline function readUInt16LE(data: Bytes, offset: Int): Int {
    return data.get(offset)
      | (data.get(offset + 1) << 8);
  }

  public static inline function readUInt32BE(data: Bytes, offset: Int): Int {
    return (data.get(offset) << 24)
      | (data.get(offset + 1) << 16)
      | (data.get(offset + 2) << 8)
      | data.get(offset + 3);
  }

  public static function readUInt32BEFromArray(data: Array<Int>, offset: Int): Int {
    return (data[offset] << 24)
      | (data[offset + 1] << 16)
      | (data[offset + 2] << 8)
      | data[offset + 3];
  }

  public static function readUInt32LEFromArray(data: Array<Int>, offset: Int): Int {
    return data[offset]
      | (data[offset + 1] << 8)
      | (data[offset + 2] << 16)
      | (data[offset + 3] << 24);
  }

  public static function readUInt16LEFromArray(data: Array<Int>, offset: Int): Int {
    return data[offset]
      | (data[offset + 1] << 8);
  }

  public static function readUInt64LE(data: Bytes, offset: Int): Int64 {
    return Int64.make(readUInt32LE(data, offset + 4), readUInt32LE(data, offset));
  }

  public static function readUInt64LEAsInt(data: Bytes, offset: Int, errorMessage: String): Int {
    var low = readUInt32LE(data, offset);
    var high = readUInt32LE(data, offset + 4);
    if (high != 0) {
      throw errorMessage;
    }
    return low;
  }

  public static function writeUInt32LE(buffer: BytesBuffer, value: Int): Void {
    buffer.addByte(value & 0xFF);
    buffer.addByte((value >>> 8) & 0xFF);
    buffer.addByte((value >>> 16) & 0xFF);
    buffer.addByte((value >>> 24) & 0xFF);
  }

  public static function writeUInt32BE(buffer: BytesBuffer, value: Int): Void {
    buffer.addByte((value >>> 24) & 0xFF);
    buffer.addByte((value >>> 16) & 0xFF);
    buffer.addByte((value >>> 8) & 0xFF);
    buffer.addByte(value & 0xFF);
  }

  public static function writeUInt64LE(buffer: BytesBuffer, value: Int): Void {
    writeUInt32LE(buffer, value);
    writeUInt32LE(buffer, 0);
  }
}
