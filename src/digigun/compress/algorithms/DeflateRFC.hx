package digigun.compress.algorithms;

import digigun.compress.ICompressionLevelSupport;
import digigun.compress.ICompressor;
import digigun.compress.IStreamingCompressionSupport;
import digigun.compress.IStreamingDecoder;
import digigun.compress.IStreamingEncoder;
import digigun.compress.algorithms.rfc1951.RfcBitWriter;
import digigun.compress.algorithms.rfc1951.RfcHuffmanCodec;
import digigun.compress.algorithms.rfc1951.IRfcBitSource;
import digigun.compress.algorithms.rfc1951.RfcLZ77;
import digigun.compress.algorithms.rfc1951.RfcLZ77.RfcLZ77Options;
import digigun.compress.algorithms.rfc1951.RfcLZ77.RfcLZ77Token;
import digigun.compress.utils.ByteFormat;
import haxe.io.Bytes;

/**
 * RFC 1951 raw DEFLATE compressor/decompressor.
 *
 * Compression selects among stored, fixed-Huffman, and dynamic-Huffman blocks.
 * Decompression supports stored, fixed-Huffman, and dynamic-Huffman blocks.
 */
@:allow(digigun.compress.algorithms.DeflateRFCStreamEncoder)
@:allow(digigun.compress.algorithms.DeflateRFCStreamDecoder)
class DeflateRFC implements ICompressor implements ICompressionLevelSupport implements IStreamingCompressionSupport {
  private static inline var MAX_COMPRESSED_BLOCK_INPUT: Int = 32768;
  private static inline var MAX_STORED_BLOCK_INPUT: Int = 65535;
  private static inline var DEFAULT_LEVEL: Int = 6;
  private static var FIXED_LITERAL_CODEC = RfcHuffmanCodec.createFixedLiteralLengthCodec();
  private static var FIXED_DISTANCE_CODEC = RfcHuffmanCodec.createFixedDistanceCodec();
  private static var CODE_LENGTH_ORDER = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];
  private static var LENGTH_BASE = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258];
  private static var LENGTH_EXTRA = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0];
  private static var DISTANCE_BASE = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577];
  private static var DISTANCE_EXTRA = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13];
  private static var LENGTH_ENCODINGS = createLengthEncodingTable();
  private static var DISTANCE_ENCODINGS = createDistanceEncodingTable();

  private var lz77: RfcLZ77;
  private var compressionLevel: Int;
  private var lz77Options: RfcLZ77Options;
  private var chunkCandidates: Array<Int>;

  public function new(?level: Int) {
    lz77 = new RfcLZ77();
    setCompressionLevel(level != null ? level : DEFAULT_LEVEL);
  }

  public static function encode(data: Bytes, ?level: Int): Bytes {
    return new DeflateRFC(level).compress(data);
  }

  public static function decode(data: Bytes): Bytes {
    return new DeflateRFC().decompress(data);
  }

  public function getName(): String {
    return "deflate-rfc";
  }

  public function setCompressionLevel(level: Int): Void {
    compressionLevel = clampCompressionLevel(level);
    lz77Options = createLz77Options();
    chunkCandidates = createChunkCandidatesForLevel();
  }

  public function getCompressionLevel(): Int {
    return compressionLevel;
  }

  public function supportsStreaming(): Bool {
    return true;
  }

  public function createEncoder(): IStreamingEncoder {
    return new DeflateRFCStreamEncoder(this);
  }

  public function createDecoder(): IStreamingDecoder {
    return new DeflateRFCStreamDecoder();
  }

  public static function getFixedLiteralCodec(): RfcHuffmanCodec {
    return FIXED_LITERAL_CODEC;
  }

  public static function getFixedDistanceCodec(): RfcHuffmanCodec {
    return FIXED_DISTANCE_CODEC;
  }

  public static function getCodeLengthOrder(): Array<Int> {
    return CODE_LENGTH_ORDER;
  }

  public function compress(data: Bytes): Bytes {
    var writer = new RfcBitWriter();
    appendCompressedData(writer, data, true);
    return writer.getBytes();
  }

  public function decompress(data: Bytes): Bytes {
    var decoder = new DeflateRFCStreamDecoder();
    var output = decoder.write(data);
    var tail = decoder.finish();
    var unread = decoder.getUnreadInput();
    if (unread.length != 0) {
      throw "Trailing bytes after DEFLATE stream";
    }
    return concatBytes(output, tail);
  }

  public static function decodeCodeLengths(reader: IRfcBitSource, codec: RfcHuffmanCodec, count: Int): Array<Int> {
    var lengths = [];

    while (lengths.length < count) {
      var symbol = codec.decodeSymbol(reader);

      if (symbol <= 15) {
        lengths.push(symbol);
      } else if (symbol == 16) {
        if (lengths.length == 0) {
          throw "Invalid repeated code length";
        }

        var repeatCount = reader.readBits(2) + 3;
        var previousLength = lengths[lengths.length - 1];
        for (i in 0...repeatCount) {
          lengths.push(previousLength);
        }
      } else if (symbol == 17) {
        var repeatZeros = reader.readBits(3) + 3;
        for (i in 0...repeatZeros) {
          lengths.push(0);
        }
      } else if (symbol == 18) {
        var longRepeatZeros = reader.readBits(7) + 11;
        for (i in 0...longRepeatZeros) {
          lengths.push(0);
        }
      } else {
        throw "Invalid code-length symbol: " + symbol;
      }
    }

    if (lengths.length > count) {
      throw "Code length sequence exceeded expected size";
    }

    return lengths;
  }

  public static function normalizeDistanceLengths(lengths: Array<Int>): Array<Int> {
    var hasCode = false;
    for (length in lengths) {
      if (length != 0) {
        hasCode = true;
        break;
      }
    }

    if (hasCode) {
      return lengths;
    }

    return [1];
  }

  private function chooseBestBlock(data: Bytes, tokens: Array<RfcLZ77Token>): { blockType: Int, estimatedLength: Int } {
    var bestType = 0;
    var bestLength = estimateStoredBlockLength(data);

    var fixedLength = estimateFixedBlockLength(tokens);
    if (fixedLength < bestLength) {
      bestLength = fixedLength;
      bestType = 1;
    }

    if (compressionLevel >= 3) {
      var dynamicLength = estimateDynamicBlockLength(tokens);
      if (dynamicLength >= 0 && dynamicLength < bestLength) {
        bestLength = dynamicLength;
        bestType = 2;
      }
    }

    return {
      blockType: bestType,
      estimatedLength: bestLength
    };
  }

  private function writeStoredStream(writer: RfcBitWriter, data: Bytes): Void {
    var offset = 0;
    while (offset < data.length) {
      var blockLength = data.length - offset;
      if (blockLength > MAX_STORED_BLOCK_INPUT) {
        blockLength = MAX_STORED_BLOCK_INPUT;
      }
      var isFinal = offset + blockLength >= data.length;
      writeStoredBlock(writer, sliceBytes(data, offset, blockLength), isFinal);
      offset += blockLength;
    }
  }

  private function appendCompressedData(writer: RfcBitWriter, data: Bytes, isFinal: Bool): Void {
    if (data.length == 0) {
      if (compressionLevel == 0) {
        writeStoredBlock(writer, Bytes.alloc(0), isFinal);
      } else {
        writeFixedBlock(writer, [], isFinal);
      }
      return;
    }

    if (compressionLevel == 0) {
      writeStoredStreamWithFinal(writer, data, isFinal);
      return;
    }

    var plan = buildCompressionPlan(data);
    for (i in 0...plan.length) {
      var block = plan[i];
      var blockIsFinal = isFinal && i == plan.length - 1;

      switch (block.blockType) {
        case 0:
          writeStoredBlock(writer, block.data, blockIsFinal);
        case 1:
          writeFixedBlock(writer, block.tokens, blockIsFinal);
        case 2:
          writeDynamicBlock(writer, block.tokens, blockIsFinal);
        default:
          throw "Unsupported DEFLATE block type";
      }
    }
  }

  private function appendSyncFlush(writer: RfcBitWriter): Void {
    writeStoredBlock(writer, Bytes.alloc(0), false);
  }

  private function writeStoredStreamWithFinal(writer: RfcBitWriter, data: Bytes, isFinal: Bool): Void {
    var offset = 0;
    while (offset < data.length) {
      var blockLength = data.length - offset;
      if (blockLength > MAX_STORED_BLOCK_INPUT) {
        blockLength = MAX_STORED_BLOCK_INPUT;
      }
      var blockIsFinal = isFinal && offset + blockLength >= data.length;
      writeStoredBlock(writer, sliceBytes(data, offset, blockLength), blockIsFinal);
      offset += blockLength;
    }
  }

  private function buildCompressionPlan(data: Bytes): Array<CompressionPlanBlock> {
    var estimateCache = new Map<String, CompressionPlanEstimate>();
    var planCache = new Map<Int, CompressionPlanDecision>();
    var plan = [];
    var offset = 0;

    while (offset < data.length) {
      var decision = chooseChunkPlan(data, offset, estimateCache, planCache);
      var choice = getCompressionPlanEstimate(data, offset, decision.chunkLength, estimateCache);
      var chunk = choice.data;
      var tokens = choice.tokens;
      plan.push({
        blockType: choice.blockType,
        data: chunk,
        tokens: tokens
      });
      offset += chunk.length;
    }

    return plan;
  }

  private function chooseChunkPlan(data: Bytes, offset: Int, estimateCache: Map<String, CompressionPlanEstimate>, planCache: Map<Int, CompressionPlanDecision>): CompressionPlanDecision {
    if (planCache.exists(offset)) {
      return planCache.get(offset);
    }

    var remaining = data.length - offset;
    if (remaining <= 0) {
      var terminal = {
        chunkLength: 0,
        totalEstimatedLength: 0
      };
      planCache.set(offset, terminal);
      return terminal;
    }

    var best: Null<CompressionPlanDecision> = null;

    for (candidateLength in getCandidateChunkLengths(remaining)) {
      var estimate = getCompressionPlanEstimate(data, offset, candidateLength, estimateCache);
      var nextOffset = offset + candidateLength;
      var nextDecision = chooseChunkPlan(data, nextOffset, estimateCache, planCache);
      var totalEstimatedLength = estimate.estimatedLength + nextDecision.totalEstimatedLength;

      if (best == null
        || totalEstimatedLength < best.totalEstimatedLength
        || (totalEstimatedLength == best.totalEstimatedLength && candidateLength > best.chunkLength)) {
        best = {
          chunkLength: candidateLength,
          totalEstimatedLength: totalEstimatedLength
        };
      }
    }

    if (best == null) {
      throw "Failed to choose DEFLATE chunk plan";
    }

    planCache.set(offset, best);
    return best;
  }

  private function getCompressionPlanEstimate(data: Bytes, offset: Int, length: Int, estimateCache: Map<String, CompressionPlanEstimate>): CompressionPlanEstimate {
    var key = offset + ":" + length;
    if (estimateCache.exists(key)) {
      return estimateCache.get(key);
    }

    var chunk = sliceBytes(data, offset, length);
    var tokens = lz77.tokenize(chunk, lz77Options);
    var bestBlock = chooseBestBlock(chunk, tokens);
    var estimate = {
      blockType: bestBlock.blockType,
      data: chunk,
      tokens: tokens,
      estimatedLength: bestBlock.estimatedLength
    };
    estimateCache.set(key, estimate);
    return estimate;
  }

  private function getCandidateChunkLengths(remaining: Int): Array<Int> {
    return getUniqueCandidateChunkLengths(remaining, chunkCandidates);
  }

  private function getUniqueCandidateChunkLengths(remaining: Int, source: Array<Int>): Array<Int> {
    var candidates = [];

    for (candidate in source) {
      if (candidate < remaining && candidate <= MAX_COMPRESSED_BLOCK_INPUT) {
        candidates.push(candidate);
      }
    }

    var finalLength = remaining > MAX_COMPRESSED_BLOCK_INPUT ? MAX_COMPRESSED_BLOCK_INPUT : remaining;
    if (candidates.length == 0 || candidates[candidates.length - 1] != finalLength) {
      candidates.push(finalLength);
    }

    if (remaining <= MAX_COMPRESSED_BLOCK_INPUT && finalLength != remaining) {
      candidates.push(remaining);
    }

    candidates.sort(function(a: Int, b: Int): Int {
      return a - b;
    });

    var unique = [];
    var last = -1;
    for (candidate in candidates) {
      if (candidate != last && candidate > 0) {
        unique.push(candidate);
        last = candidate;
      }
    }

    return unique;
  }

  private function createChunkCandidatesForLevel(): Array<Int> {
    if (compressionLevel <= 2) {
      return [1024, 4096, 8192, 16384, 32768];
    }
    if (compressionLevel <= 5) {
      return [1024, 4096, 8192, 16384, 32768];
    }
    if (compressionLevel <= 7) {
      return [4096, 8192, 16384, 32768];
    }
    return [8192, 16384, 32768];
  }

  private function createLz77Options(): RfcLZ77Options {
    switch (compressionLevel) {
      case 1:
        return {
          maxChainLength: 8,
          maxChainCapacity: 16,
          niceMatchLength: 16,
          useLazyMatching: false,
          lazyLookahead: 0,
          useOptimalParsing: false,
          optimalParseDepth: 0,
          maxMatchCandidates: 2
        };
      case 2:
        return {
          maxChainLength: 16,
          maxChainCapacity: 32,
          niceMatchLength: 24,
          useLazyMatching: false,
          lazyLookahead: 0,
          useOptimalParsing: false,
          optimalParseDepth: 0,
          maxMatchCandidates: 2
        };
      case 3:
        return {
          maxChainLength: 24,
          maxChainCapacity: 48,
          niceMatchLength: 32,
          useLazyMatching: false,
          lazyLookahead: 0,
          useOptimalParsing: false,
          optimalParseDepth: 0,
          maxMatchCandidates: 3
        };
      case 4:
        return {
          maxChainLength: 32,
          maxChainCapacity: 64,
          niceMatchLength: 48,
          useLazyMatching: true,
          lazyLookahead: 1,
          useOptimalParsing: false,
          optimalParseDepth: 0,
          maxMatchCandidates: 3
        };
      case 5:
        return {
          maxChainLength: 48,
          maxChainCapacity: 96,
          niceMatchLength: 64,
          useLazyMatching: true,
          lazyLookahead: 1,
          useOptimalParsing: false,
          optimalParseDepth: 0,
          maxMatchCandidates: 4
        };
      case 6:
        return {
          maxChainLength: 64,
          maxChainCapacity: 128,
          niceMatchLength: 96,
          useLazyMatching: true,
          lazyLookahead: 2,
          useOptimalParsing: false,
          optimalParseDepth: 0,
          maxMatchCandidates: 4
        };
      case 7:
        return {
          maxChainLength: 96,
          maxChainCapacity: 192,
          niceMatchLength: 128,
          useLazyMatching: true,
          lazyLookahead: 2,
          useOptimalParsing: false,
          optimalParseDepth: 0,
          maxMatchCandidates: 5
        };
      case 8:
        return {
          maxChainLength: 128,
          maxChainCapacity: 256,
          niceMatchLength: 192,
          useLazyMatching: true,
          lazyLookahead: 3,
          useOptimalParsing: false,
          optimalParseDepth: 0,
          maxMatchCandidates: 5
        };
      default:
        return {
          maxChainLength: 224,
          maxChainCapacity: 448,
          niceMatchLength: RfcLZ77.MAX_MATCH,
          useLazyMatching: true,
          lazyLookahead: 4,
          useOptimalParsing: false,
          optimalParseDepth: 0,
          maxMatchCandidates: 7
        };
    }
  }

  private static function clampCompressionLevel(level: Int): Int {
    if (level < 0) {
      return 0;
    }
    if (level > 9) {
      return 9;
    }
    return level;
  }

  private function writeStoredBlock(writer: RfcBitWriter, data: Bytes, isFinal: Bool): Void {
    writer.writeBits(isFinal ? 1 : 0, 1);
    writer.writeBits(0, 2);
    writer.alignToByte();
    writer.writeAlignedByte(data.length & 0xFF);
    writer.writeAlignedByte((data.length >> 8) & 0xFF);

    var invertedLength = data.length ^ 0xFFFF;
    writer.writeAlignedByte(invertedLength & 0xFF);
    writer.writeAlignedByte((invertedLength >> 8) & 0xFF);

    for (i in 0...data.length) {
      writer.writeAlignedByte(data.get(i));
    }
  }

  private function estimateStoredBlockLength(data: Bytes): Int {
    var writer = new RfcBitWriter();
    writeStoredBlock(writer, data, true);
    return writer.getBytes().length;
  }

  private function writeFixedBlock(writer: RfcBitWriter, tokens: Array<RfcLZ77Token>, isFinal: Bool): Void {
    writer.writeBits(isFinal ? 1 : 0, 1);
    writer.writeBits(1, 2);
    writeCompressedTokens(writer, tokens, FIXED_LITERAL_CODEC, FIXED_DISTANCE_CODEC);
  }

  private function estimateFixedBlockLength(tokens: Array<RfcLZ77Token>): Int {
    var writer = new RfcBitWriter();
    writeFixedBlock(writer, tokens, true);
    return writer.getBytes().length;
  }

  private function estimateDynamicBlockLength(tokens: Array<RfcLZ77Token>): Int {
    var encoded = encodeBlockToBytes(function(writer) {
      writeDynamicBlock(writer, tokens, true);
    });
    return encoded != null ? encoded.length : -1;
  }

  private function writeDynamicBlock(writer: RfcBitWriter, tokens: Array<RfcLZ77Token>, isFinal: Bool): Void {
    var stats = collectTokenStats(tokens);
    var literalLengths = buildCodeLengths(stats.literalFrequencies, 15);
    if (literalLengths == null || literalLengths[256] == 0) {
      throw "Failed to build literal/length Huffman tree";
    }

    var distanceLengths = buildCodeLengths(stats.distanceFrequencies, 15);
    if (distanceLengths == null) {
      throw "Failed to build distance Huffman tree";
    }

    var lastLiteralIndex = literalLengths.length - 1;
    while (lastLiteralIndex > 257 && literalLengths[lastLiteralIndex] == 0) {
      lastLiteralIndex--;
    }
    var hlit = lastLiteralIndex + 1;

    var lastDistanceIndex = distanceLengths.length - 1;
    while (lastDistanceIndex > 0 && distanceLengths[lastDistanceIndex] == 0) {
      lastDistanceIndex--;
    }
    var hdist = lastDistanceIndex + 1;

    var trimmedLiteralLengths = [];
    for (i in 0...hlit) {
      trimmedLiteralLengths.push(literalLengths[i]);
    }

    var trimmedDistanceLengths = [];
    for (i in 0...hdist) {
      trimmedDistanceLengths.push(distanceLengths[i]);
    }

    var literalCodec = new RfcHuffmanCodec(trimmedLiteralLengths);
    var distanceCodec = new RfcHuffmanCodec(trimmedDistanceLengths);

    var combinedLengths = [];
    for (length in trimmedLiteralLengths) {
      combinedLengths.push(length);
    }
    for (length in trimmedDistanceLengths) {
      combinedLengths.push(length);
    }

    var encodedCodeLengths = encodeCodeLengthSequence(combinedLengths);
    var codeLengthFrequencies = [];
    for (i in 0...19) {
      codeLengthFrequencies.push(0);
    }
    for (entry in encodedCodeLengths) {
      codeLengthFrequencies[entry.symbol]++;
    }

    var codeLengthCodeLengths = buildCodeLengths(codeLengthFrequencies, 7);
    if (codeLengthCodeLengths == null) {
      throw "Failed to build code-length Huffman tree";
    }

    var hclen = 4;
    for (i in 0...CODE_LENGTH_ORDER.length) {
      if (codeLengthCodeLengths[CODE_LENGTH_ORDER[i]] != 0) {
        hclen = i + 1;
      }
    }

    var codeLengthCodec = new RfcHuffmanCodec(codeLengthCodeLengths);
    writer.writeBits(isFinal ? 1 : 0, 1);
    writer.writeBits(2, 2);
    writer.writeBits(hlit - 257, 5);
    writer.writeBits(hdist - 1, 5);
    writer.writeBits(hclen - 4, 4);

    for (i in 0...hclen) {
      writer.writeBits(codeLengthCodeLengths[CODE_LENGTH_ORDER[i]], 3);
    }

    for (entry in encodedCodeLengths) {
      codeLengthCodec.encodeSymbol(writer, entry.symbol);
      if (entry.extraBits > 0) {
        writer.writeBits(entry.extraValue, entry.extraBits);
      }
    }

    writeCompressedTokens(writer, tokens, literalCodec, distanceCodec);
  }

  private function encodeBlockToBytes(writeBlock: RfcBitWriter -> Void): Null<Bytes> {
    try {
      var writer = new RfcBitWriter();
      writeBlock(writer);
      return writer.getBytes();
    } catch (_: Dynamic) {
      return null;
    }
  }

  private function writeCompressedTokens(writer: RfcBitWriter, tokens: Array<RfcLZ77Token>, literalCodec: RfcHuffmanCodec, distanceCodec: RfcHuffmanCodec): Void {
    for (token in tokens) {
      switch (token) {
        case Literal(value):
          literalCodec.encodeSymbol(writer, value);
        case Match(length, distance):
          var lengthEncoding = LENGTH_ENCODINGS[length];
          literalCodec.encodeSymbol(writer, lengthEncoding.symbol);
          if (lengthEncoding.extraBits > 0) {
            writer.writeBits(lengthEncoding.extraValue, lengthEncoding.extraBits);
          }

          var distanceEncoding = DISTANCE_ENCODINGS[distance];
          distanceCodec.encodeSymbol(writer, distanceEncoding.symbol);
          if (distanceEncoding.extraBits > 0) {
            writer.writeBits(distanceEncoding.extraValue, distanceEncoding.extraBits);
          }
      }
    }

    literalCodec.encodeSymbol(writer, 256);
  }

  private function collectTokenStats(tokens: Array<RfcLZ77Token>): { literalFrequencies: Array<Int>, distanceFrequencies: Array<Int> } {
    var literalFrequencies = [];
    for (i in 0...286) {
      literalFrequencies.push(0);
    }

    var distanceFrequencies = [];
    for (i in 0...30) {
      distanceFrequencies.push(0);
    }

    for (token in tokens) {
      switch (token) {
        case Literal(value):
          literalFrequencies[value]++;
        case Match(length, distance):
          literalFrequencies[LENGTH_ENCODINGS[length].symbol]++;
          distanceFrequencies[DISTANCE_ENCODINGS[distance].symbol]++;
      }
    }

    literalFrequencies[256]++;

    var hasDistanceCode = false;
    for (frequency in distanceFrequencies) {
      if (frequency > 0) {
        hasDistanceCode = true;
        break;
      }
    }

    if (!hasDistanceCode) {
      distanceFrequencies[0] = 1;
    }

    return {
      literalFrequencies: literalFrequencies,
      distanceFrequencies: distanceFrequencies
    };
  }

  private function buildCodeLengths(frequencies: Array<Int>, maxBits: Int): Null<Array<Int>> {
    var nodes: Array<HuffmanNode> = [];
    var usedSymbols = [];

    for (symbol in 0...frequencies.length) {
      if (frequencies[symbol] > 0) {
        usedSymbols.push(symbol);
        nodes.push({
          symbol: symbol,
          frequency: frequencies[symbol],
          left: null,
          right: null
        });
      }
    }

    if (nodes.length == 0) {
      return null;
    }

    var lengths = [];
    for (i in 0...frequencies.length) {
      lengths.push(0);
    }

    if (nodes.length == 1) {
      lengths[nodes[0].symbol] = 1;
      return lengths;
    }

    var queue = nodes.copy();
    while (queue.length > 1) {
      queue.sort(compareHuffmanNodes);
      var left = queue.shift();
      var right = queue.shift();
      queue.push({
        symbol: -1,
        frequency: left.frequency + right.frequency,
        left: left,
        right: right
      });
    }

    assignCodeLengths(queue[0], 0, lengths);

    var bitLengthCounts = [];
    for (i in 0...(maxBits + 1)) {
      bitLengthCounts.push(0);
    }

    var overflow = 0;
    for (symbol in usedSymbols) {
      var length = lengths[symbol];
      if (length == 0) {
        continue;
      }

      if (length > maxBits) {
        length = maxBits;
        overflow++;
      }

      lengths[symbol] = length;
      bitLengthCounts[length]++;
    }

    while (overflow > 0) {
      var bits = maxBits - 1;
      while (bits > 0 && bitLengthCounts[bits] == 0) {
        bits--;
      }

      if (bits == 0) {
        return null;
      }

      bitLengthCounts[bits]--;
      bitLengthCounts[bits + 1] += 2;
      bitLengthCounts[maxBits]--;
      overflow -= 2;
    }

    for (i in 0...lengths.length) {
      lengths[i] = 0;
    }

    usedSymbols.sort(function(a: Int, b: Int): Int {
      if (frequencies[a] < frequencies[b]) {
        return -1;
      }
      if (frequencies[a] > frequencies[b]) {
        return 1;
      }
      return a - b;
    });

    var symbolIndex = 0;
    var actualBits = maxBits;
    while (actualBits >= 1) {
      var count = bitLengthCounts[actualBits];
      for (i in 0...count) {
        if (symbolIndex >= usedSymbols.length) {
          return null;
        }
        lengths[usedSymbols[symbolIndex]] = actualBits;
        symbolIndex++;
      }
      actualBits--;
    }

    if (symbolIndex != usedSymbols.length) {
      return null;
    }

    return lengths;
  }

  private function assignCodeLengths(node: HuffmanNode, depth: Int, lengths: Array<Int>): Void {
    if (node.symbol >= 0) {
      lengths[node.symbol] = depth == 0 ? 1 : depth;
      return;
    }

    assignCodeLengths(node.left, depth + 1, lengths);
    assignCodeLengths(node.right, depth + 1, lengths);
  }

  private function compareHuffmanNodes(a: HuffmanNode, b: HuffmanNode): Int {
    if (a.frequency < b.frequency) {
      return -1;
    }
    if (a.frequency > b.frequency) {
      return 1;
    }

    return getNodeOrder(a) - getNodeOrder(b);
  }

  private function getNodeOrder(node: HuffmanNode): Int {
    if (node.symbol >= 0) {
      return node.symbol;
    }

    var leftOrder = getNodeOrder(node.left);
    var rightOrder = getNodeOrder(node.right);
    return leftOrder < rightOrder ? leftOrder : rightOrder;
  }

  private function encodeCodeLengthSequence(lengths: Array<Int>): Array<{ symbol: Int, extraBits: Int, extraValue: Int }> {
    var encoded = [];
    var index = 0;

    while (index < lengths.length) {
      var length = lengths[index];
      var runLength = 1;
      while (index + runLength < lengths.length && lengths[index + runLength] == length) {
        runLength++;
      }

      if (length == 0) {
        var remainingZeros = runLength;
        while (remainingZeros >= 11) {
          var count18 = remainingZeros > 138 ? 138 : remainingZeros;
          encoded.push({ symbol: 18, extraBits: 7, extraValue: count18 - 11 });
          remainingZeros -= count18;
        }
        if (remainingZeros >= 3) {
          encoded.push({ symbol: 17, extraBits: 3, extraValue: remainingZeros - 3 });
          remainingZeros = 0;
        }
        while (remainingZeros > 0) {
          encoded.push({ symbol: 0, extraBits: 0, extraValue: 0 });
          remainingZeros--;
        }
      } else {
        encoded.push({ symbol: length, extraBits: 0, extraValue: 0 });
        var remaining = runLength - 1;
        while (remaining >= 3) {
          var repeat = remaining > 6 ? 6 : remaining;
          encoded.push({ symbol: 16, extraBits: 2, extraValue: repeat - 3 });
          remaining -= repeat;
        }
        while (remaining > 0) {
          encoded.push({ symbol: length, extraBits: 0, extraValue: 0 });
          remaining--;
        }
      }

      index += runLength;
    }

    return encoded;
  }

  public static function decodeLengthValue(reader: IRfcBitSource, symbol: Int): Int {
    var index = symbol - 257;
    if (index < 0 || index >= LENGTH_BASE.length) {
      throw "Invalid length symbol: " + symbol;
    }

    var base = LENGTH_BASE[index];
    var extraBits = LENGTH_EXTRA[index];
    return base + (extraBits > 0 ? reader.readBits(extraBits) : 0);
  }

  public static function decodeDistanceValue(reader: IRfcBitSource, symbol: Int): Int {
    if (symbol < 0 || symbol >= DISTANCE_BASE.length) {
      throw "Invalid distance symbol: " + symbol;
    }

    var base = DISTANCE_BASE[symbol];
    var extraBits = DISTANCE_EXTRA[symbol];
    return base + (extraBits > 0 ? reader.readBits(extraBits) : 0);
  }

  private function encodeLength(length: Int): MatchEncoding {
    if (length < 3 || length > 258) {
      throw "Invalid match length: " + length;
    }

    return LENGTH_ENCODINGS[length];
  }

  private function encodeDistance(distance: Int): MatchEncoding {
    if (distance < 1 || distance > 32768) {
      throw "Invalid match distance: " + distance;
    }

    return DISTANCE_ENCODINGS[distance];
  }

  private static function createLengthEncodingTable(): Array<MatchEncoding> {
    var encodings = [];
    for (i in 0...259) {
      encodings.push(null);
    }

    for (i in 0...LENGTH_BASE.length) {
      var base = LENGTH_BASE[i];
      var extraBits = LENGTH_EXTRA[i];
      var count = 1 << extraBits;
      for (offset in 0...count) {
        var length = base + offset;
        if (length <= 258) {
          encodings[length] = {
            symbol: 257 + i,
            extraBits: extraBits,
            extraValue: offset
          };
        }
      }
    }

    return encodings;
  }

  private static function createDistanceEncodingTable(): Array<MatchEncoding> {
    var encodings = [];
    for (i in 0...32769) {
      encodings.push(null);
    }

    for (i in 0...DISTANCE_BASE.length) {
      var base = DISTANCE_BASE[i];
      var extraBits = DISTANCE_EXTRA[i];
      var count = 1 << extraBits;
      for (offset in 0...count) {
        var distance = base + offset;
        if (distance <= 32768) {
          encodings[distance] = {
            symbol: i,
            extraBits: extraBits,
            extraValue: offset
          };
        }
      }
    }

    return encodings;
  }

  private static function toBytes(values: Array<Int>): Bytes {
    return ByteFormat.fromArray(values);
  }

  private static function concatBytes(left: Bytes, right: Bytes): Bytes {
    var result = Bytes.alloc(left.length + right.length);
    for (i in 0...left.length) {
      result.set(i, left.get(i));
    }
    for (i in 0...right.length) {
      result.set(left.length + i, right.get(i));
    }
    return result;
  }

  private static function sliceBytes(data: Bytes, offset: Int, length: Int): Bytes {
    return ByteFormat.slice(data, offset, length);
  }
}

private typedef HuffmanNode = {
  var symbol: Int;
  var frequency: Int;
  var left: Null<HuffmanNode>;
  var right: Null<HuffmanNode>;
}

private typedef MatchEncoding = {
  var symbol: Int;
  var extraBits: Int;
  var extraValue: Int;
}

private typedef CompressionPlanBlock = {
  var blockType: Int;
  var data: Bytes;
  var tokens: Array<RfcLZ77Token>;
}

private typedef CompressionPlanEstimate = {
  var blockType: Int;
  var data: Bytes;
  var tokens: Array<RfcLZ77Token>;
  var estimatedLength: Int;
}

private typedef CompressionPlanDecision = {
  var chunkLength: Int;
  var totalEstimatedLength: Int;
}
