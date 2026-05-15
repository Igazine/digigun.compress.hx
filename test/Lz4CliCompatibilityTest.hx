import digigun.compress.algorithms.Lz4Frame;
import haxe.io.Bytes;
import sys.FileSystem;
import sys.io.File;

class Lz4CliCompatibilityTest {
  public static function main(): Void {
    trace("=== LZ4 CLI Compatibility Test ===");

    if (Sys.command("lz4", ["-V"]) != 0) {
      trace("Skipping LZ4 CLI compatibility test: lz4 command is unavailable");
      return;
    }

    var codec = new Lz4Frame();
    var payload = buildPayload();
    var compressed = codec.compress(payload);
    var compressedPath = "bin/lz4_cli_compatibility.lz4";
    var restoredPath = "bin/lz4_cli_compatibility.out";

    if (!FileSystem.exists("bin")) {
      FileSystem.createDirectory("bin");
    }

    File.saveBytes(compressedPath, compressed);

    var exitCode = Sys.command("lz4", ["-d", "-f", compressedPath, restoredPath]);
    if (exitCode != 0) {
      throw "Failed to decompress library output with lz4 CLI";
    }

    var restored = File.getBytes(restoredPath);
    if (!bytesEqual(payload, restored)) {
      throw "LZ4 CLI compatibility mismatch";
    }

    if (FileSystem.exists(compressedPath)) {
      FileSystem.deleteFile(compressedPath);
    }
    if (FileSystem.exists(restoredPath)) {
      FileSystem.deleteFile(restoredPath);
    }

    trace("✓ LZ4 CLI compatibility test passed");
  }

  private static function buildPayload(): Bytes {
    var buffer = new StringBuf();
    for (i in 0...2048) {
      buffer.add("cli-check:");
      buffer.add(Std.string(i % 23));
      buffer.add(":");
      buffer.add((i % 5) == 0 ? "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" : "abcdef0123456789abcdef0123456789");
      buffer.add("\n");
    }
    return Bytes.ofString(buffer.toString());
  }

  private static function bytesEqual(a: Bytes, b: Bytes): Bool {
    if (a.length != b.length) {
      return false;
    }
    for (i in 0...a.length) {
      if (a.get(i) != b.get(i)) {
        return false;
      }
    }
    return true;
  }
}
