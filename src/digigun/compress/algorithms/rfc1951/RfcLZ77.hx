package digigun.compress.algorithms.rfc1951;

import haxe.io.Bytes;

enum RfcLZ77Token {
  Literal(value: Int);
  Match(length: Int, distance: Int);
}

typedef RfcLZ77Options = {
  var maxChainLength: Int;
  var maxChainCapacity: Int;
  var niceMatchLength: Int;
  var useLazyMatching: Bool;
  var lazyLookahead: Int;
  var useOptimalParsing: Bool;
  var optimalParseDepth: Int;
  var maxMatchCandidates: Int;
}

/**
 * RFC 1951-compatible LZ77 matcher for DEFLATE.
 */
class RfcLZ77 {
  public static inline var WINDOW_SIZE: Int = 32768;
  public static inline var MIN_MATCH: Int = 3;
  public static inline var MAX_MATCH: Int = 258;

  public function new() {
  }

  public function tokenize(data: Bytes, ?options: RfcLZ77Options): Array<RfcLZ77Token> {
    var effectiveOptions = options != null ? options : getDefaultOptions();
    var tokens = [];
    var shortChains = new Map<Int, Array<Int>>();
    var longChains = new Map<Int, Array<Int>>();
    var position = 0;

    while (position < data.length) {
      if (effectiveOptions.useOptimalParsing) {
        var action = chooseOptimalAction(data, shortChains, longChains, position, effectiveOptions);
        if (action.length >= MIN_MATCH) {
          tokens.push(Match(action.length, action.distance));
          for (offset in 0...action.length) {
            addPosition(shortChains, longChains, data, position + offset, effectiveOptions);
          }
          position += action.length;
        } else {
          tokens.push(Literal(data.get(position)));
          addPosition(shortChains, longChains, data, position, effectiveOptions);
          position++;
        }
        continue;
      }

      var currentMatch = findBestMatch(data, shortChains, longChains, position, effectiveOptions, null);
      var bestLength = currentMatch.length;
      var bestDistance = currentMatch.distance;

      if (bestLength >= MIN_MATCH && estimateMatchGain(bestLength, bestDistance) <= 0) {
        bestLength = 0;
        bestDistance = 0;
      }

      if (bestLength >= MIN_MATCH && effectiveOptions.useLazyMatching && effectiveOptions.lazyLookahead > 0) {
        var currentScore = scoreMatch(bestLength, bestDistance) - literalRunPenalty(0);
        var shouldDefer = false;
        var recentPositions = [];
        var lookahead = 1;

        while (lookahead <= effectiveOptions.lazyLookahead && position + lookahead < data.length) {
          recentPositions.push(position + lookahead - 1);
          var nextMatch = findBestMatch(data, shortChains, longChains, position + lookahead, effectiveOptions, recentPositions);
          if (nextMatch.length >= MIN_MATCH && estimateMatchGain(nextMatch.length, nextMatch.distance) > 0) {
            var nextScore = scoreMatch(nextMatch.length, nextMatch.distance) - literalRunPenalty(lookahead);
            if (nextScore > currentScore) {
              shouldDefer = true;
              break;
            }
          }
          lookahead++;
        }

        if (shouldDefer) {
          tokens.push(Literal(data.get(position)));
          addPosition(shortChains, longChains, data, position, effectiveOptions);
          position++;
          continue;
        }
      }

      if (bestLength >= MIN_MATCH) {
        tokens.push(Match(bestLength, bestDistance));
        for (offset in 0...bestLength) {
          addPosition(shortChains, longChains, data, position + offset, effectiveOptions);
        }
        position += bestLength;
      } else {
        tokens.push(Literal(data.get(position)));
        addPosition(shortChains, longChains, data, position, effectiveOptions);
        position++;
      }
    }

    return tokens;
  }

  public function reconstruct(tokens: Array<RfcLZ77Token>): Bytes {
    var output = [];

    for (token in tokens) {
      switch (token) {
        case Literal(value):
          output.push(value & 0xFF);
        case Match(length, distance):
          var start = output.length - distance;
          if (start < 0) {
            throw "Invalid LZ77 match distance";
          }
          for (i in 0...length) {
            output.push(output[start + i]);
          }
      }
    }

    return toBytes(output);
  }

  private function addPosition(shortChains: Map<Int, Array<Int>>, longChains: Map<Int, Array<Int>>, data: Bytes, position: Int, options: RfcLZ77Options): Void {
    if (position + MIN_MATCH > data.length) {
      return;
    }

    addPositionToChain(shortChains, makeShortKey(data, position), position, options.maxChainCapacity);

    if (position + 4 <= data.length) {
      addPositionToChain(longChains, makeLongKey(data, position), position, options.maxChainCapacity);
    }
  }

  private function addPositionToChain(chains: Map<Int, Array<Int>>, key: Int, position: Int, maxCapacity: Int): Void {
    var chain = chains.get(key);
    if (chain == null) {
      chain = [];
      chains.set(key, chain);
    }

    chain.push(position);
    if (chain.length > maxCapacity) {
      chain.splice(0, chain.length - maxCapacity);
    }
  }

  private function findBestMatch(data: Bytes, shortChains: Map<Int, Array<Int>>, longChains: Map<Int, Array<Int>>, position: Int, options: RfcLZ77Options, recentPositions: Null<Array<Int>>): { length: Int, distance: Int } {
    var candidates = findMatchCandidates(data, shortChains, longChains, position, options, recentPositions, 1);
    return candidates.length > 0 ? candidates[0] : { length: 0, distance: 0 };
  }

  private function findMatchCandidates(data: Bytes, shortChains: Map<Int, Array<Int>>, longChains: Map<Int, Array<Int>>, position: Int, options: RfcLZ77Options, recentPositions: Null<Array<Int>>, maxCandidates: Int): Array<{ length: Int, distance: Int }> {
    var bestLength = 0;
    var bestDistance = 0;
    var found = [];
    var seen = new Map<String, Bool>();

    if (position + MIN_MATCH > data.length || options.maxChainLength <= 0) {
      return found;
    }

    var shortKey = makeShortKey(data, position);
    var longKey = position + 4 <= data.length ? makeLongKey(data, position) : -1;

    if (recentPositions != null) {
      var recentIndex = recentPositions.length - 1;
      while (recentIndex >= 0) {
        var recentCandidate = recentPositions[recentIndex];
        var recentDistance = position - recentCandidate;
        if (recentDistance > 0 && recentDistance <= WINDOW_SIZE) {
          if (recentCandidate + MIN_MATCH > data.length || makeShortKey(data, recentCandidate) != shortKey) {
            recentIndex--;
            continue;
          }
          var recentLength = measureMatch(data, recentCandidate, position);
          if (recentLength > bestLength || (recentLength == bestLength && recentLength >= MIN_MATCH && recentDistance < bestDistance)) {
            bestLength = recentLength;
            bestDistance = recentDistance;
            if (bestLength >= options.niceMatchLength || bestLength == MAX_MATCH) {
              addCandidate(found, seen, bestLength, bestDistance);
              return sortAndTrimCandidates(found, maxCandidates);
            }
          }
          addCandidate(found, seen, recentLength, recentDistance);
        }
        recentIndex--;
      }
    }

    if (longKey != -1) {
      var longChain = longChains.get(longKey);
      if (longChain != null) {
        var longResult = scanChain(data, position, options, longChain, bestLength, bestDistance, found, seen, maxCandidates, options.maxChainLength);
        bestLength = longResult.bestLength;
        bestDistance = longResult.bestDistance;
        if (longResult.shouldStop) {
          return sortAndTrimCandidates(found, maxCandidates);
        }
      }
    }

    var shortChain = shortChains.get(shortKey);
    if (shortChain == null) {
      return sortAndTrimCandidates(found, maxCandidates);
    }

    var shortScanLimit = options.maxChainLength;
    if (bestLength >= 4) {
      shortScanLimit = Std.int((options.maxChainLength + 1) / 2);
      if (shortScanLimit < 1) {
        shortScanLimit = 1;
      }
    }

    var shortResult = scanChain(data, position, options, shortChain, bestLength, bestDistance, found, seen, maxCandidates, shortScanLimit);
    bestLength = shortResult.bestLength;
    bestDistance = shortResult.bestDistance;

    return sortAndTrimCandidates(found, maxCandidates);
  }

  private function scanChain(
    data: Bytes,
    position: Int,
    options: RfcLZ77Options,
    chain: Array<Int>,
    bestLength: Int,
    bestDistance: Int,
    found: Array<{ length: Int, distance: Int }>,
    seen: Map<String, Bool>,
    maxCandidates: Int,
    scanLimit: Int
  ): { bestLength: Int, bestDistance: Int, shouldStop: Bool } {
    var chainIndex = chain.length - 1;
    var examined = 0;

    while (chainIndex >= 0 && examined < scanLimit) {
      var candidate = chain[chainIndex];
      var distance = position - candidate;
      if (distance <= 0) {
        chainIndex--;
        examined++;
        continue;
      }
      if (distance > WINDOW_SIZE) {
        break;
      }

      if (bestLength >= MIN_MATCH
        && distance >= bestDistance
        && candidate + bestLength < data.length
        && position + bestLength < data.length
        && data.get(candidate + bestLength) != data.get(position + bestLength)) {
        chainIndex--;
        examined++;
        continue;
      }

      var matchLength = measureMatch(data, candidate, position);
      if (matchLength > bestLength || (matchLength == bestLength && matchLength >= MIN_MATCH && distance < bestDistance)) {
        bestLength = matchLength;
        bestDistance = distance;
        if (bestLength >= options.niceMatchLength || bestLength == MAX_MATCH) {
          addCandidate(found, seen, bestLength, bestDistance);
          return { bestLength: bestLength, bestDistance: bestDistance, shouldStop: true };
        }
      }
      addCandidate(found, seen, matchLength, distance);

      chainIndex--;
      examined++;
    }

    return { bestLength: bestLength, bestDistance: bestDistance, shouldStop: false };
  }

  private function getDefaultOptions(): RfcLZ77Options {
    return {
      maxChainLength: 64,
      maxChainCapacity: 128,
      niceMatchLength: 96,
      useLazyMatching: true,
      lazyLookahead: 1,
      useOptimalParsing: false,
      optimalParseDepth: 0,
      maxMatchCandidates: 4
    };
  }

  private function chooseOptimalAction(data: Bytes, shortChains: Map<Int, Array<Int>>, longChains: Map<Int, Array<Int>>, startPosition: Int, options: RfcLZ77Options): { length: Int, distance: Int } {
    var maxPosition = startPosition + options.optimalParseDepth;
    if (maxPosition > data.length) {
      maxPosition = data.length;
    }

    var horizon = maxPosition - startPosition;
    var costs = [];
    var decisions = [];
    for (i in 0...(horizon + 1)) {
      costs.push(0);
      decisions.push({ length: 0, distance: 0 });
    }

    var position = maxPosition - 1;
    while (position >= startPosition) {
      var localIndex = position - startPosition;
      var bestCost = estimateLiteralBitCost(data.get(position)) + costs[localIndex + 1];
      var bestDecision = { length: 0, distance: 0 };
      var recentPositions = [];
      for (recent in startPosition...position) {
        recentPositions.push(recent);
      }

      var candidates = findMatchCandidates(data, shortChains, longChains, position, options, recentPositions, options.maxMatchCandidates);
      for (candidate in candidates) {
        if (candidate.length < MIN_MATCH) {
          continue;
        }
        if (estimateMatchGain(candidate.length, candidate.distance) <= 0) {
          continue;
        }
        var nextPosition = position + candidate.length;
        var suffixCost = nextPosition <= maxPosition ? costs[nextPosition - startPosition] : 0;
        var candidateCost = estimateMatchBitCost(candidate.length, candidate.distance) + suffixCost;
        if (candidateCost < bestCost) {
          bestCost = candidateCost;
          bestDecision = candidate;
        }
      }

      costs[localIndex] = bestCost;
      decisions[localIndex] = bestDecision;
      position--;
    }

    return decisions[0];
  }

  private function addCandidate(found: Array<{ length: Int, distance: Int }>, seen: Map<String, Bool>, length: Int, distance: Int): Void {
    if (length < MIN_MATCH || distance <= 0) {
      return;
    }

    var key = length + ":" + distance;
    if (seen.exists(key)) {
      return;
    }
    seen.set(key, true);
    found.push({ length: length, distance: distance });
  }

  private function sortAndTrimCandidates(found: Array<{ length: Int, distance: Int }>, maxCandidates: Int): Array<{ length: Int, distance: Int }> {
    found.sort(function(a, b) {
      var scoreA = scoreMatch(a.length, a.distance);
      var scoreB = scoreMatch(b.length, b.distance);
      if (scoreA > scoreB) {
        return -1;
      }
      if (scoreA < scoreB) {
        return 1;
      }
      if (a.length > b.length) {
        return -1;
      }
      if (a.length < b.length) {
        return 1;
      }
      return a.distance - b.distance;
    });

    if (found.length > maxCandidates) {
      found.splice(maxCandidates, found.length - maxCandidates);
    }

    return found;
  }

  private function scoreMatch(length: Int, distance: Int): Int {
    if (length < MIN_MATCH) {
      return -0x3FFFFFFF;
    }

    return (estimateMatchGain(length, distance) << 8) - (distanceBitPenalty(distance) << 2);
  }

  private function literalRunPenalty(length: Int): Int {
    return length * estimateLiteralBitCost(0) << 8;
  }

  private function distanceBitPenalty(distance: Int): Int {
    var bits = 0;
    var value = distance;
    while (value > 1) {
      value = value >>> 1;
      bits++;
    }
    return bits;
  }

  private function estimateLiteralBitCost(value: Int): Int {
    return 8;
  }

  private function estimateMatchBitCost(length: Int, distance: Int): Int {
    return 8 + lengthCodeExtraBits(length) + 5 + distanceCodeExtraBits(distance);
  }

  private function estimateMatchGain(length: Int, distance: Int): Int {
    return length * estimateLiteralBitCost(0) - estimateMatchBitCost(length, distance);
  }

  private function lengthCodeExtraBits(length: Int): Int {
    if (length <= 10) return 0;
    if (length <= 18) return 1;
    if (length <= 34) return 2;
    if (length <= 66) return 3;
    if (length <= 130) return 4;
    if (length <= 257) return 5;
    return 0;
  }

  private function distanceCodeExtraBits(distance: Int): Int {
    if (distance <= 4) return 0;
    var code = 0;
    var base = 1;
    while (code < 29 && base < distance) {
      code++;
      if (code < 4) {
        base++;
      } else {
        var extraBits = Std.int((code - 2) / 2);
        base += 1 << extraBits;
      }
    }
    if (code < 4) {
      return 0;
    }
    return Std.int((code - 2) / 2);
  }

  private function measureMatch(data: Bytes, candidate: Int, position: Int): Int {
    var maxLength = data.length - position;
    if (maxLength > MAX_MATCH) {
      maxLength = MAX_MATCH;
    }

    var length = 0;
    while (length < maxLength && data.get(candidate + length) == data.get(position + length)) {
      length++;
    }

    return length;
  }

  private static inline function makeShortKey(data: Bytes, position: Int): Int {
    return data.get(position) | (data.get(position + 1) << 8) | (data.get(position + 2) << 16);
  }

  private static inline function makeLongKey(data: Bytes, position: Int): Int {
    return makeShortKey(data, position) | (data.get(position + 3) << 24);
  }

  private static function toBytes(values: Array<Int>): Bytes {
    var result = Bytes.alloc(values.length);
    for (i in 0...values.length) {
      result.set(i, values[i] & 0xFF);
    }
    return result;
  }
}
