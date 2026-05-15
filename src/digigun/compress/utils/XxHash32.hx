package digigun.compress.utils;

import haxe.io.Bytes;

class XxHash32 {
  private static inline var PRIME1: Int = 0x9E3779B1;
  private static inline var PRIME2: Int = 0x85EBCA77;
  private static inline var PRIME3: Int = 0xC2B2AE3D;
  private static inline var PRIME4: Int = 0x27D4EB2F;
  private static inline var PRIME5: Int = 0x165667B1;

  public static function compute(data: Bytes, ?seed: Int): Int {
    return update(seed != null ? seed : 0, data, 0, data.length);
  }

  public static function update(seed: Int, data: Bytes, offset: Int, length: Int): Int {
    var index = offset;
    var end = offset + length;
    var hash: Int;

    if (length >= 16) {
      var limit = end - 16;
      var v1 = seed + PRIME1 + PRIME2;
      var v2 = seed + PRIME2;
      var v3 = seed;
      var v4 = seed - PRIME1;

      while (index <= limit) {
        v1 = round(v1, readUInt32LE(data, index));
        index += 4;
        v2 = round(v2, readUInt32LE(data, index));
        index += 4;
        v3 = round(v3, readUInt32LE(data, index));
        index += 4;
        v4 = round(v4, readUInt32LE(data, index));
        index += 4;
      }

      hash = rotl(v1, 1) + rotl(v2, 7) + rotl(v3, 12) + rotl(v4, 18);
    } else {
      hash = seed + PRIME5;
    }

    hash += length;

    while (index + 4 <= end) {
      hash += multiply(readUInt32LE(data, index), PRIME3);
      hash = multiply(rotl(hash, 17), PRIME4);
      index += 4;
    }

    while (index < end) {
      hash += multiply(data.get(index), PRIME5);
      hash = multiply(rotl(hash, 11), PRIME1);
      index++;
    }

    hash ^= hash >>> 15;
    hash = multiply(hash, PRIME2);
    hash ^= hash >>> 13;
    hash = multiply(hash, PRIME3);
    hash ^= hash >>> 16;
    return hash;
  }

  private static inline function round(accumulator: Int, input: Int): Int {
    return multiply(rotl(accumulator + multiply(input, PRIME2), 13), PRIME1);
  }

  private static inline function rotl(value: Int, bits: Int): Int {
    return (value << bits) | (value >>> (32 - bits));
  }

  private static inline function multiply(a: Int, b: Int): Int {
    return a * b;
  }

  private static inline function readUInt32LE(data: Bytes, offset: Int): Int {
    return data.get(offset)
      | (data.get(offset + 1) << 8)
      | (data.get(offset + 2) << 16)
      | (data.get(offset + 3) << 24);
  }
}
