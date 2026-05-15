import digigun.compress.algorithms.GzipRFC;
import digigun.compress.algorithms.Lz4Frame;
import digigun.compress.algorithms.Snappy;
import haxe.io.Bytes;
import sys.io.Process;

class CliPipeInteropTest {
  private static inline var SNZIP_PATH: String = "/opt/homebrew/Cellar/snzip/1.0.5/bin/snzip";

  public static function main(): Void {
    trace("=== CLI Pipe Interop Test ===");

    testGzipPipeInterop();
    testLz4PipeInterop();
    testSnappyPipeInterop();

    trace("✓ CLI pipe interop tests passed");
  }

  private static function testGzipPipeInterop(): Void {
    var command = "gzip";
    if (!isCommandAvailable(command, ["-V"])) {
      trace("Skipping gzip pipe interop test: gzip command is unavailable");
      return;
    }

    var codec = new GzipRFC(6);
    var payload = buildPayload("gzip", 2200);

    var cliCompressed = runCommand(command, ["-c", "-6"], payload);
    var libraryRestored = codec.decompress(cliCompressed);
    assertBytesEqual(payload, libraryRestored, "gzip cli->library");

    var libraryCompressed = codec.compress(payload);
    var cliRestored = runCommand(command, ["-d", "-c"], libraryCompressed);
    assertBytesEqual(payload, cliRestored, "gzip library->cli");
  }

  private static function testLz4PipeInterop(): Void {
    var command = "lz4";
    if (!isCommandAvailable(command, ["-V"])) {
      trace("Skipping LZ4 pipe interop test: lz4 command is unavailable");
      return;
    }

    var codec = new Lz4Frame();
    var payload = buildPayload("lz4", 2200);

    var cliCompressed = runCommand(command, ["-q", "-z", "-c", "-6"], payload);
    var libraryRestored = codec.decompress(cliCompressed);
    assertBytesEqual(payload, libraryRestored, "lz4 cli->library");

    var libraryCompressed = codec.compress(payload);
    var cliRestored = runCommand(command, ["-q", "-d", "-c"], libraryCompressed);
    assertBytesEqual(payload, cliRestored, "lz4 library->cli");
  }

  private static function testSnappyPipeInterop(): Void {
    var command = resolveSnzipCommand();
    if (command == null) {
      trace("Skipping Snappy pipe interop test: snzip command is unavailable");
      return;
    }

    var codec = new Snappy();
    var payload = buildPayload("snappy", 900);

    var cliCompressed = runCommand(command, ["-t", "raw", "-s", Std.string(payload.length), "-c"], payload);
    var libraryRestored = codec.decompress(cliCompressed);
    assertBytesEqual(payload, libraryRestored, "snappy cli->library");

    var libraryCompressed = codec.compress(payload);
    var cliRestored = runCommand(command, ["-d", "-t", "raw", "-c"], libraryCompressed);
    assertBytesEqual(payload, cliRestored, "snappy library->cli");
  }

  private static function resolveSnzipCommand(): Null<String> {
    if (isCommandAvailable(SNZIP_PATH, ["-h"])) {
      return SNZIP_PATH;
    }
    if (isCommandAvailable("snzip", ["-h"])) {
      return "snzip";
    }
    return null;
  }

  private static function isCommandAvailable(command: String, args: Array<String>): Bool {
    try {
      var process = new Process(command, args);
      process.stdin.close();
      process.stdout.readAll();
      process.stderr.readAll();
      var exitCode = process.exitCode();
      process.close();
      return exitCode == 0;
    } catch (_: Dynamic) {
      return false;
    }
  }

  private static function runCommand(command: String, args: Array<String>, input: Bytes): Bytes {
    var process = new Process(command, args);

    if (input.length > 0) {
      process.stdin.writeFullBytes(input, 0, input.length);
    }
    process.stdin.close();

    var output = process.stdout.readAll();
    var errorOutput = process.stderr.readAll().toString();
    var exitCode = process.exitCode();
    process.close();

    if (exitCode != 0) {
      throw "Command failed: " + command + " " + args.join(" ") + (errorOutput.length > 0 ? " :: " + errorOutput : "");
    }

    return output;
  }

  private static function buildPayload(prefix: String, count: Int): Bytes {
    var buffer = new StringBuf();
    for (i in 0...count) {
      buffer.add(prefix);
      buffer.add(":");
      buffer.add(Std.string(i % 31));
      buffer.add(":");
      if ((i % 11) == 0) {
        buffer.add("AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA");
      } else if ((i % 7) == 0) {
        buffer.add("0123456789abcdef0123456789abcdef");
      } else {
        buffer.add("The quick brown fox jumps over the lazy dog.");
      }
      buffer.add("\n");
    }
    return Bytes.ofString(buffer.toString());
  }

  private static function assertBytesEqual(expected: Bytes, actual: Bytes, label: String): Void {
    if (expected.length != actual.length) {
      throw label + " length mismatch: expected " + expected.length + ", got " + actual.length;
    }
    for (i in 0...expected.length) {
      if (expected.get(i) != actual.get(i)) {
        throw label + " byte mismatch at index " + i;
      }
    }
  }
}
