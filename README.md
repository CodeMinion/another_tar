# Another_Tar

A pure Dart library for reading and extracting TAR archives in a random-access fashion without extracting the entire archive.

## Supported Formats

Currently supported:
- Uncompressed TAR (`.tar`)
  - V7 TAR
  - POSIX.1-1988 USTAR
  - GNU TAR (including LongName / LongLink and base-256 sizes)
  - POSIX.1-2001 PAX extended headers (per-file `'x'` and global `'g'`)

Planned for future releases:
- Gzip-compressed TAR (`.tar.gz` / `.tgz`) via streaming decompression
- Streaming entry extraction (`Stream<List<int>>`) for large files

## Usage

```dart
import 'dart:convert';
import 'package:another_tar/tar_reader.dart';

Future<void> main() async {
  final tarFile = await TarArchiveReader.open('archive.tar');
  final entries = await tarFile.getArchiveEntries();

  for (final entry in entries) {
    print('${entry.name} (${entry.size} bytes)');
  }

  final entry = await tarFile.findEntry(name: 'hello_world.txt');
  final bytes = await tarFile.extractEntry(entry: entry);
  print(utf8.decode(bytes));
}
```

