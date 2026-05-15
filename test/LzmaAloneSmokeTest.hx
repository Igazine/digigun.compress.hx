import digigun.compress.algorithms.LzmaAlone;
import haxe.io.Bytes;

class LzmaAloneSmokeTest {
  public static function main(): Void {
    trace("=== LZMA Alone Smoke Test ===");

    var codec = new LzmaAlone();

    assertThrows(function() {
      codec.decompress(Bytes.alloc(0));
    }, "too short");

    assertThrows(function() {
      codec.decompress(Bytes.ofHex("FF000000000000000000000000"));
    }, "unsupported properties");

    assertThrows(function() {
      codec.compress(Bytes.ofString("test"));
    }, "not implemented");

    trace("✓ LZMA alone smoke test passed");
  }

  private static function assertThrows(fn: Void -> Void, expectedSubstring: String): Void {
    var thrown = false;
    try {
      fn();
    } catch (error: Dynamic) {
      thrown = true;
      var message = Std.string(error).toLowerCase();
      if (message.indexOf(expectedSubstring) == -1) {
        throw "Unexpected error: " + error;
      }
    }

    if (!thrown) {
      throw "Expected exception containing `" + expectedSubstring + "`";
    }
  }
}
