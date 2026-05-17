# digigun.compress.hx

Zero-dependency, RFC-compliant, cross-target-compatible byte-stream compression for Haxe.

## Current Status

The current public API is implemented entirely in pure Haxe:

- `DeflateRFC` for raw RFC 1951 DEFLATE streams
- `ZlibRFC` for RFC 1950 zlib streams
- `GzipRFC` for RFC 1952 gzip streams
- `Lz4Frame` for standard LZ4 frame streams
- `LzmaAlone` for LZMA-Alone decoding and interoperability coverage
- `Snappy` for raw Snappy byte-stream compression

These implementations are pure Haxe, target-friendly, and verified against externally produced sample streams in `samples/`.

The RFC path now also exposes incremental streaming encoders and decoders for `DeflateRFC`, `ZlibRFC`, and `GzipRFC`.
Their `flush()` method now forces a decodable block boundary for mid-stream delivery.
`Lz4Frame` also now exposes incremental streaming encode/decode support for independent-block LZ4 frames.

## Scope

This is a data compression library for byte streams.

- in scope: raw DEFLATE, zlib, gzip, LZ4 frame, Snappy, LZMA-Alone, checksums, compression levels, interoperability tests
- out of scope: ZIP-style archive/file containers, directory handling, file-management APIs

Files under `samples/` are test fixtures only.

## Installation

```bash
haxelib git digigun.compress.hx https://github.com/igazine/digigun.compress.hx
```

## Preferred Usage

### Direct Usage

```haxe
import digigun.compress.algorithms.DeflateRFC;
import haxe.io.Bytes;

var data = Bytes.ofString("Hello, World!");
var compressed = DeflateRFC.encode(data, 6);
var restored = DeflateRFC.decode(compressed);
```

### Streaming Usage

```haxe
import digigun.compress.algorithms.GzipRFC;
import haxe.io.Bytes;

var gzip = new GzipRFC(6);
var encoder = gzip.createEncoder();

var part1 = encoder.write(Bytes.ofString("Hello "));
var part2 = encoder.write(Bytes.ofString("streaming "));
var part3 = encoder.finish();
```

### Instance Usage

```haxe
import digigun.compress.algorithms.GzipRFC;
import haxe.io.Bytes;

var data = Bytes.ofString("Hello, wrappers!");
var gzip = new GzipRFC(6);
var compressed = gzip.compress(data);
var restored = gzip.decompress(compressed);
```

### Streaming Usage Via Instances

```haxe
import digigun.compress.algorithms.GzipRFC;
import haxe.io.Bytes;

var codec = new GzipRFC(6);
var encoder = codec.createEncoder();
var decoder = codec.createDecoder();

var first = encoder.write(Bytes.ofString("hello "));
var boundary = encoder.flush();
var second = encoder.write(Bytes.ofString("world"));
var tail = encoder.finish();
```

## Compression Levels

Algorithms that support configurable compression use the common `0-9` scale:

- `0`: stored / uncompressed mode
- `1`: fastest compressed mode
- `9`: strongest available compression mode

Currently supported on:

- `DeflateRFC`
- `ZlibRFC`
- `GzipRFC`

## Streaming API

Streaming-capable compressors expose the same streaming surface:

- `supportsStreaming()`
- `createEncoder()`
- `createDecoder()`

Streaming-capable compressors return non-null encoder/decoder instances.

The current dedicated streaming interfaces are:

- `IStreamingEncoder`
- `IStreamingDecoder`

Current streaming-capable classes:

- `DeflateRFC`
- `ZlibRFC`
- `GzipRFC`
- `Lz4Frame`

Current non-streaming standard-format classes:

- `LzmaAlone` (decode-only; compression not implemented)
- `Snappy`

## Tests

### RFC Test Entry Points

```bash
haxe test/build_rfc_components_test.hxml
neko test/rfc_components_test.n

haxe test/build_rfc_deflate_roundtrip.hxml
neko test/rfc_deflate_roundtrip.n

haxe test/build_rfc_deflate_interop.hxml
neko test/rfc_deflate_interop.n

haxe test/build_rfc_level_test.hxml
neko test/rfc_level_test.n

haxe test/build_rfc_wrapper_test.hxml
neko test/rfc_wrapper_test.n

haxe test/build_rfc_streaming_test.hxml
neko test/rfc_streaming_test.n

haxe test/build_rfc_streaming_adversarial_test.hxml
neko test/rfc_streaming_adversarial_test.n

haxe test/build_lz4_frame_test.hxml
neko test/lz4_frame_test.n

haxe test/build_lz4_cli_compatibility_test.hxml
neko test/lz4_cli_compatibility_test.n

haxe test/build_lzma_alone_smoke_test.hxml
neko test/lzma_alone_smoke_test.n

haxe test/build_lzma_alone_interop_test.hxml
neko test/lzma_alone_interop_test.n

haxe test/build_snappy_test.hxml
neko test/snappy_test.n

haxe test/build_cli_pipe_interop_test.hxml
neko test/cli_pipe_interop_test.n

haxe test/build_cross_compression_behavior_test.hxml
neko test/cross_compression_behavior_test.n
```

`build_cli_pipe_interop_test.hxml` is optional and uses locally installed CLI tools over stdin/stdout pipes instead of checked-in binary fixtures. It currently probes `gzip`, `lz4`, and `snzip`, and skips any format whose tool is unavailable on the local machine.

`build_cross_compression_behavior_test.hxml` exercises already-compressed payloads through the writable codecs to verify stable round-trip behavior on incompressible or nested-compression data.

### External Fixtures

The RFC tests use externally produced fixtures from `samples/`, including:

- `*.deflate`
- `*.zlib`
- `*.gzip`

Additional non-RFC interoperability fixtures currently include:

- `*.lz4`
- `*.lzma`
- local Snappy CLI pipe interop via `snzip`
- nested compression fixtures such as gzip payloads wrapped again with gzip or LZMA

This is the main interoperability target for the current implementation stage.

## Main Files

- `src/digigun/compress/algorithms/DeflateRFC.hx`
- `src/digigun/compress/algorithms/ZlibRFC.hx`
- `src/digigun/compress/algorithms/GzipRFC.hx`
- `src/digigun/compress/algorithms/Lz4Frame.hx`
- `src/digigun/compress/algorithms/LzmaAlone.hx`
- `src/digigun/compress/algorithms/Snappy.hx`

## License

MIT
