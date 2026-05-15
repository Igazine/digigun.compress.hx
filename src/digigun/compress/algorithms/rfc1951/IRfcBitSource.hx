package digigun.compress.algorithms.rfc1951;

interface IRfcBitSource {
  function readBits(count: Int): Int;
}
