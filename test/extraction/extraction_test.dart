import 'dart:convert';
import 'dart:typed_data';
import 'package:another_tar/tar_reader.dart';
import 'package:test/test.dart';
import 'package:universal_io/io.dart';

void main() {
  group('TAR Archive Extraction tests', () {
    const testTarPath = 'test/SampleTar.tar';
    const testTarGzPath = 'test/SampleTar.tar.gz';

    test('should open a valid USTAR archive successfully', () async {
      final tarFile = await TarArchiveReader.open(testTarPath);
      expect(tarFile, isNotNull);
      expect(tarFile, isA<TarFile>());
    });

    test('should retrieve entries with TAR-specific attributes', () async {
      final tarFile = await TarArchiveReader.open(testTarPath);
      final entries = await tarFile.getArchiveEntries();

      expect(entries, isNotEmpty);

      final helloEntry =
          entries.firstWhere((e) => e.name == 'SampleTar/hello_world.txt');
      expect(helloEntry.size, equals(20));
      expect(helloEntry.isDirectory, isFalse);
      expect(helloEntry.typeFlag, equals(TarEntryType.regularFile));
      expect(helloEntry.dataOffset, greaterThan(0));
      expect(helloEntry.dataOffset % 512, equals(0));
      expect(helloEntry.mode, greaterThan(0));
      expect(helloEntry.checksum, greaterThan(0));
      expect(helloEntry.modified.isUtc, isTrue);
      expect(helloEntry.linkName, isNull);

      final sampleEntry = entries
          .firstWhere((e) => e.name == 'SampleTar/subfolder_test/sample.txt');
      expect(sampleEntry.size, equals(19));
      expect(sampleEntry.isDirectory, isFalse);
      expect(sampleEntry.typeFlag, equals(TarEntryType.regularFile));

      final subfolderEntry = entries.firstWhere(
        (e) =>
            e.name == 'SampleTar/subfolder_test/' ||
            e.name == 'SampleTar/subfolder_test',
      );
      expect(subfolderEntry.isDirectory, isTrue);
      expect(subfolderEntry.typeFlag, equals(TarEntryType.directory));
      expect(subfolderEntry.size, equals(0));
    });

    test(
      'should extract individual entry content in random-access fashion',
      () async {
        final tarFile = await TarArchiveReader.open(testTarPath);

        // Extract subfolder_test/sample.txt directly without extracting earlier entries.
        final sampleEntry =
            await tarFile.findEntry(name: 'SampleTar/subfolder_test/sample.txt');
        final sampleBytes = await tarFile.extractEntry(entry: sampleEntry);
        expect(sampleBytes.length, equals(19));
        expect(utf8.decode(sampleBytes), equals('Sample inner file.\n'));

        // Extract hello_world.txt.
        final helloEntry =
            await tarFile.findEntry(name: 'SampleTar/hello_world.txt');
        final helloBytes = await tarFile.extractEntry(entry: helloEntry);
        expect(helloBytes.length, equals(20));
        expect(utf8.decode(helloBytes), equals('Hello world sample.\n'));

        // Extracting a directory entry returns empty bytes.
        final dirEntry = await tarFile.findEntry(name: 'subfolder_test');
        final dirBytes = await tarFile.extractEntry(entry: dirEntry);
        expect(dirBytes, isEmpty);
      },
    );

    group('findEntry tests', () {
      test('should find an entry by exact and relative name', () async {
        final tarFile = await TarArchiveReader.open(testTarPath);

        final helloExact =
            await tarFile.findEntry(name: 'SampleTar/hello_world.txt');
        expect(helloExact.name, equals('SampleTar/hello_world.txt'));
        expect(helloExact.size, equals(20));

        final helloRelative = await tarFile.findEntry(name: 'hello_world.txt');
        expect(helloRelative.name, equals('SampleTar/hello_world.txt'));

        final sampleRelative =
            await tarFile.findEntry(name: 'subfolder_test/sample.txt');
        expect(
          sampleRelative.name,
          equals('SampleTar/subfolder_test/sample.txt'),
        );
        expect(sampleRelative.size, equals(19));

        final dirWithoutSlash =
            await tarFile.findEntry(name: 'SampleTar/subfolder_test');
        expect(dirWithoutSlash.isDirectory, isTrue);
      });

      test('should throw TarException when entry is not found', () async {
        final tarFile = await TarArchiveReader.open(testTarPath);
        expect(
          () => tarFile.findEntry(name: 'non_existent.txt'),
          throwsA(isA<TarException>()),
        );
      });
    });

    group('universal_io support tests', () {
      test('should open and read archive using openFile', () async {
        final file = File(testTarPath);
        final tarFile = await TarArchiveReader.openFile(file: file);
        final entries = await tarFile.getArchiveEntries();
        expect(entries, isNotEmpty);

        final helloEntry = await tarFile.findEntry(name: 'hello_world.txt');
        expect(helloEntry.size, equals(20));
      });

      test('should open and read archive using openUri', () async {
        final uri = Uri.file(testTarPath);
        final tarFile = await TarArchiveReader.openUri(uri: uri);
        final entries = await tarFile.getArchiveEntries();
        expect(entries, isNotEmpty);

        final helloEntry = await tarFile.findEntry(name: 'hello_world.txt');
        expect(helloEntry.size, equals(20));
      });

      test('openFile should throw TarException when file does not exist',
          () async {
        final file = File('test/does_not_exist.tar');
        expect(
          () => TarArchiveReader.openFile(file: file),
          throwsA(isA<TarException>()),
        );
      });

      test('openUri should throw TarException when file does not exist',
          () async {
        final uri = Uri.file('test/does_not_exist.tar');
        expect(
          () => TarArchiveReader.openUri(uri: uri),
          throwsA(isA<TarException>()),
        );
      });
    });

    group('error handling tests', () {
      test('should throw TarException when opening a non-existent file',
          () async {
        expect(
          () => TarArchiveReader.open('test/does_not_exist.tar'),
          throwsA(isA<TarException>()),
        );
      });

      test('should throw TarException when file is too short', () async {
        expect(
          () => TarArchiveReader.open('pubspec.yaml'),
          throwsA(isA<TarException>()),
        );
      });

      test(
        'should throw descriptive TarException for gzipped .tar.gz archives',
        () async {
          expect(
            () => TarArchiveReader.open(testTarGzPath),
            throwsA(
              isA<TarException>().having(
                (e) => e.message.toLowerCase(),
                'message',
                contains('gzip'),
              ),
            ),
          );
        },
      );
    });

    group('extended TAR dialect tests (GNU, PAX, multi-block, corrupt)', () {
      late Directory tempDir;

      setUp(() async {
        tempDir = await Directory.systemTemp.createTemp('another_tar_test_');
      });

      tearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      test('should parse GNU LongName, LongLink, and multi-block binary data',
          () async {
        final longName =
            'deep/${'very_long_directory_name_' * 5}target_binary.bin';
        final longLinkTarget =
            'targets/${'another_very_long_link_target_' * 4}dest.txt';
        final binaryPayload = Uint8List.fromList(
          List<int>.generate(4096 + 137, (i) => i % 251),
        );

        final builder = BytesBuilder();
        // 1. GNU LongName + multi-block binary file
        builder.add(_buildGnuLongMetaBlock(0x4C, longName));
        builder.add(
          _buildTarHeader(
            name: longName.substring(0, 100),
            size: binaryPayload.length,
            typeFlag: 0x30,
          ),
        );
        builder.add(_padToBlock(binaryPayload));

        // 2. GNU LongLink + symbolic link
        builder.add(_buildGnuLongMetaBlock(0x4B, longLinkTarget));
        builder.add(
          _buildTarHeader(
            name: 'my_symlink',
            size: 0,
            typeFlag: 0x32,
            linkName: longLinkTarget.substring(0, 100),
          ),
        );

        // End-of-archive zero blocks.
        builder.add(Uint8List(1024));

        final archiveFile = File('${tempDir.path}/gnu_extended.tar');
        await archiveFile.writeAsBytes(builder.toBytes());

        final tarFile = await TarArchiveReader.openFile(file: archiveFile);
        final entries = await tarFile.getArchiveEntries();
        expect(entries.length, equals(2));

        final binEntry = await tarFile.findEntry(name: longName);
        expect(binEntry.size, equals(binaryPayload.length));
        expect(binEntry.typeFlag, equals(TarEntryType.regularFile));

        final extracted = await tarFile.extractEntry(entry: binEntry);
        expect(extracted, equals(binaryPayload));

        final linkEntry = await tarFile.findEntry(name: 'my_symlink');
        expect(linkEntry.typeFlag, equals(TarEntryType.symbolicLink));
        expect(linkEntry.linkName, equals(longLinkTarget));
      });

      test('should parse POSIX PAX global and per-file extended headers',
          () async {
        final utf8LongPath =
            'unicode_dir/${'café_日本語_' * 10}file.txt';
        final payload = utf8.encode('PAX extended header payload!');

        final globalPaxData = _buildPaxPayload({'uname': 'pax_global_user'});
        final filePaxData = _buildPaxPayload({
          'path': utf8LongPath,
          'gname': 'pax_file_group',
        });

        final builder = BytesBuilder();
        // Global PAX header ('g')
        builder.add(
          _buildTarHeader(
            name: 'pax_global_header',
            size: globalPaxData.length,
            typeFlag: 0x67,
          ),
        );
        builder.add(_padToBlock(globalPaxData));

        // Per-file PAX header ('x')
        builder.add(
          _buildTarHeader(
            name: 'PaxHeader/file.txt',
            size: filePaxData.length,
            typeFlag: 0x78,
          ),
        );
        builder.add(_padToBlock(filePaxData));

        // Actual file header + payload
        builder.add(
          _buildTarHeader(
            name: 'truncated_name.txt',
            size: payload.length,
            typeFlag: 0x30,
          ),
        );
        builder.add(_padToBlock(Uint8List.fromList(payload)));

        // End-of-archive zero blocks.
        builder.add(Uint8List(1024));

        final archiveFile = File('${tempDir.path}/pax_extended.tar');
        await archiveFile.writeAsBytes(builder.toBytes());

        final tarFile = await TarArchiveReader.openFile(file: archiveFile);
        final entry = await tarFile.findEntry(name: utf8LongPath);
        expect(entry.name, equals(utf8LongPath));
        expect(entry.userName, equals('pax_global_user'));
        expect(entry.groupName, equals('pax_file_group'));

        final extracted = await tarFile.extractEntry(entry: entry);
        expect(utf8.decode(extracted), equals('PAX extended header payload!'));
      });

      test('should throw TarException on invalid header checksum', () async {
        final corruptFile = File('${tempDir.path}/corrupt.tar');
        final bytes = Uint8List(1024);
        for (int i = 0; i < 100; i++) {
          bytes[i] = 0x41; // 'A'
        }
        await corruptFile.writeAsBytes(bytes);

        expect(
          () => TarArchiveReader.openFile(file: corruptFile),
          throwsA(isA<TarException>()),
        );
      });

      test('should throw TarException on truncated archive payload', () async {
        final truncatedFile = File('${tempDir.path}/truncated.tar');
        // Header claims 2048 bytes of payload, but no payload follows.
        final header = _buildTarHeader(
          name: 'missing_data.bin',
          size: 2048,
          typeFlag: 0x30,
        );
        await truncatedFile.writeAsBytes(header);

        expect(
          () => TarArchiveReader.openFile(file: truncatedFile),
          throwsA(isA<TarException>()),
        );
      });
    });
  });
}

// -----------------------------------------------------------------------------
// Test helpers for building synthetic TAR blocks
// -----------------------------------------------------------------------------

Uint8List _buildTarHeader({
  required String name,
  required int size,
  required int typeFlag,
  String linkName = '',
  int mode = 0x1A4, // 0644
  int uid = 1000,
  int gid = 1000,
  int mtime = 1700000000,
}) {
  final header = Uint8List(512);

  _writeAscii(header, 0, 100, name);
  _writeOctal(header, 100, 8, mode);
  _writeOctal(header, 108, 8, uid);
  _writeOctal(header, 116, 8, gid);
  _writeOctal(header, 124, 12, size);
  _writeOctal(header, 136, 12, mtime);

  // Fill checksum field with spaces prior to calculating checksum.
  for (int i = 148; i < 156; i++) {
    header[i] = 0x20;
  }

  header[156] = typeFlag;
  _writeAscii(header, 157, 100, linkName);

  // POSIX USTAR magic "ustar\0" and version "00".
  _writeAscii(header, 257, 6, 'ustar');
  header[263] = 0x30;
  header[264] = 0x30;

  int sum = 0;
  for (int i = 0; i < 512; i++) {
    sum += header[i];
  }
  _writeOctal(header, 148, 7, sum);
  header[155] = 0x20;

  return header;
}

Uint8List _buildGnuLongMetaBlock(int typeFlag, String value) {
  final bytes = Uint8List.fromList([...utf8.encode(value), 0]);
  final builder = BytesBuilder();
  builder.add(
    _buildTarHeader(
      name: '././@LongLink',
      size: bytes.length,
      typeFlag: typeFlag,
    ),
  );
  builder.add(_padToBlock(bytes));
  return builder.toBytes();
}

Uint8List _buildPaxPayload(Map<String, String> records) {
  final builder = BytesBuilder();
  for (final entry in records.entries) {
    final body = utf8.encode(' ${entry.key}=${entry.value}\n');
    int totalLength = body.length + 1;
    while (true) {
      final lenPrefix = ascii.encode(totalLength.toString());
      final candidate = lenPrefix.length + body.length;
      if (candidate == totalLength) {
        builder.add(lenPrefix);
        builder.add(body);
        break;
      }
      totalLength = candidate;
    }
  }
  return builder.toBytes();
}

Uint8List _padToBlock(Uint8List data) {
  final remainder = data.length % 512;
  if (remainder == 0) {
    return data;
  }
  final padded = Uint8List(data.length + (512 - remainder));
  padded.setRange(0, data.length, data);
  return padded;
}

void _writeAscii(Uint8List target, int offset, int maxLen, String value) {
  final bytes = utf8.encode(value);
  final len = bytes.length < maxLen ? bytes.length : maxLen;
  target.setRange(offset, offset + len, bytes);
}

void _writeOctal(Uint8List target, int offset, int length, int value) {
  final octal = value.toRadixString(8).padLeft(length - 1, '0');
  final bytes = ascii.encode(octal);
  final copyLen = bytes.length < length - 1 ? bytes.length : length - 1;
  target.setRange(offset, offset + copyLen, bytes);
  target[offset + length - 1] = 0;
}

