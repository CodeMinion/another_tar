import 'dart:convert';
import 'dart:typed_data';
import 'package:universal_io/io.dart';

import '../domain/extraction_domain_tar_archive_entry.dart';
import '../domain/extraction_domain_tar_exception.dart';
import '../domain/extraction_domain_tar_file.dart';

/// Concrete infrastructure implementation of the [TarFile] interface for
/// uncompressed TAR archives.
///
/// This class parses 512-byte TAR headers (V7, POSIX USTAR, GNU TAR, and
/// POSIX PAX) sequentially while seeking directly past file payloads using
/// [RandomAccessFile], enabling O(1) random-access single-file extraction
/// without decompressing or extracting the entire archive.
///
/// Implements the **Facade** design pattern by hiding binary TAR header
/// parsing, checksum verification, and extended header resolution behind
/// [TarFile].
///
/// TODO(gzip): Future addition — add a `GzipTarFileImpl` strategy backed by
/// `universal_io`'s `GZipCodec` to support `.tar.gz` / `.tgz` archives via
/// streaming skip-and-read when magic bytes `0x1F 0x8B` are detected.
class TarFileImpl implements TarFile {
  static const int _blockSize = 512;
  static const int _gzipMagic0 = 0x1F;
  static const int _gzipMagic1 = 0x8B;

  /// The TAR archive file.
  final File _file;

  /// The indexed entries parsed from the TAR archive.
  final List<TarArchiveEntry> _entries = [];

  /// Creates a new [TarFileImpl] instance.
  TarFileImpl._(this._file);

  /// Opens and indexes the TAR archive at [filePath].
  ///
  /// Returns a [TarFile] containing the archive entries.
  /// Throws a [TarException] if opening or header parsing fails.
  static Future<TarFileImpl> open(String filePath) {
    return openFile(File(filePath));
  }

  /// Opens and indexes the TAR archive from the specified [file].
  ///
  /// Returns a [TarFile] containing the archive entries.
  /// Throws a [TarException] if opening or header parsing fails.
  static Future<TarFileImpl> openFile(File file) async {
    try {
      final tarFile = TarFileImpl._(file);
      await tarFile._parse();
      return tarFile;
    } catch (e, stackTrace) {
      stderr.writeln('Error opening TAR file "${file.path}": $e\n$stackTrace');
      if (e is TarException) {
        rethrow;
      }
      throw TarException('Failed to open TAR archive: ${file.path}', e);
    }
  }

  /// Opens and indexes the TAR archive from the specified [uri].
  ///
  /// Returns a [TarFile] containing the archive entries.
  /// Throws a [TarException] if opening or header parsing fails.
  static Future<TarFileImpl> openUri(Uri uri) async {
    try {
      return await openFile(File.fromUri(uri));
    } catch (e, stackTrace) {
      stderr.writeln('Error opening TAR URI "$uri": $e\n$stackTrace');
      if (e is TarException) {
        rethrow;
      }
      throw TarException('Failed to open TAR URI: $uri', e);
    }
  }

  /// Scans TAR 512-byte headers sequentially and seeks directly past file
  /// payloads without reading file data into memory.
  Future<void> _parse() async {
    if (!await _file.exists()) {
      throw TarException('TAR file does not exist: ${_file.path}');
    }

    final raf = await _file.open(mode: FileMode.read);
    try {
      final fileLength = await raf.length();

      // Check for gzip magic bytes (0x1F 0x8B) before the 512-byte TAR block
      // check because small .tar.gz archives can compress below 512 bytes.
      // TODO(gzip): Dispatch to a streaming GZipCodec-backed TarFile strategy.
      if (fileLength >= 2) {
        final magicBytes = await raf.read(2);
        if (magicBytes.length == 2 &&
            magicBytes[0] == _gzipMagic0 &&
            magicBytes[1] == _gzipMagic1) {
          throw const TarException(
            'Gzip-compressed TAR archives (.tar.gz / .tgz) are not yet supported; '
            'only uncompressed .tar archives are currently supported',
          );
        }
        await raf.setPosition(0);
      }

      if (fileLength < _blockSize) {
        throw const TarException(
          'File is too short to be a valid TAR archive (must be at least 512 bytes)',
        );
      }

      final Map<String, String> globalPaxHeaders = {};
      Map<String, String> pendingPaxHeaders = {};
      String? pendingGnuLongName;
      String? pendingGnuLongLink;

      int offset = 0;
      while (offset + _blockSize <= fileLength) {
        await raf.setPosition(offset);
        final header = await raf.read(_blockSize);
        if (header.length < _blockSize) {
          break;
        }

        // Two consecutive zero blocks (or a zero block at end) mark EOF.
        if (_isZeroBlock(header)) {
          break;
        }

        // Validate TAR header checksum.
        final storedChecksum = _parseOctal(header, 148, 8);
        if (storedChecksum == null ||
            !_verifyChecksum(header, storedChecksum)) {
          throw TarException(
            'Invalid TAR header checksum at offset $offset',
          );
        }

        final typeFlagByte = header[156];
        final rawSize = _parseTarInt(header, 124, 12);
        if (rawSize < 0) {
          throw TarException(
            'Invalid negative entry size ($rawSize) at offset $offset',
          );
        }

        final dataOffset = offset + _blockSize;

        // Handle GNU and PAX extended metadata blocks (small payloads).
        if (typeFlagByte == 0x4C) {
          // GNU LongName ('L')
          final metaBytes = await _readMetadataPayload(
            raf,
            dataOffset,
            rawSize,
            fileLength,
          );
          pendingGnuLongName = _decodeCString(metaBytes);
          offset = dataOffset + _roundUpToBlock(rawSize);
          continue;
        } else if (typeFlagByte == 0x4B) {
          // GNU LongLink ('K')
          final metaBytes = await _readMetadataPayload(
            raf,
            dataOffset,
            rawSize,
            fileLength,
          );
          pendingGnuLongLink = _decodeCString(metaBytes);
          offset = dataOffset + _roundUpToBlock(rawSize);
          continue;
        } else if (typeFlagByte == 0x78) {
          // PAX per-file extended header ('x')
          final metaBytes = await _readMetadataPayload(
            raf,
            dataOffset,
            rawSize,
            fileLength,
          );
          pendingPaxHeaders = _parsePaxRecords(metaBytes);
          offset = dataOffset + _roundUpToBlock(rawSize);
          continue;
        } else if (typeFlagByte == 0x67) {
          // PAX global extended header ('g')
          final metaBytes = await _readMetadataPayload(
            raf,
            dataOffset,
            rawSize,
            fileLength,
          );
          globalPaxHeaders.addAll(_parsePaxRecords(metaBytes));
          offset = dataOffset + _roundUpToBlock(rawSize);
          continue;
        }

        // Merge global and per-file PAX headers (per-file takes precedence).
        final effectivePax = <String, String>{
          ...globalPaxHeaders,
          ...pendingPaxHeaders,
        };

        final entrySize = effectivePax.containsKey('size')
            ? int.tryParse(effectivePax['size']!) ?? rawSize
            : rawSize;

        if (entrySize < 0 || dataOffset + entrySize > fileLength) {
          throw TarException(
            'TAR archive is truncated: entry at offset $offset expects '
            '$entrySize bytes but archive ends at $fileLength',
          );
        }

        // Resolve name: PAX path > GNU LongName > USTAR prefix/name > raw name.
        final String name = _resolveEntryName(
          header: header,
          paxHeaders: effectivePax,
          gnuLongName: pendingGnuLongName,
        );

        // Resolve link target: PAX linkpath > GNU LongLink > raw linkname.
        final String? linkName = _resolveLinkName(
          header: header,
          paxHeaders: effectivePax,
          gnuLongLink: pendingGnuLongLink,
        );

        final mode = _parseTarInt(header, 100, 8);
        final uid = effectivePax.containsKey('uid')
            ? int.tryParse(effectivePax['uid']!) ??
                _parseTarInt(header, 108, 8)
            : _parseTarInt(header, 108, 8);
        final gid = effectivePax.containsKey('gid')
            ? int.tryParse(effectivePax['gid']!) ??
                _parseTarInt(header, 116, 8)
            : _parseTarInt(header, 116, 8);

        final modified = _resolveModifiedTime(header, effectivePax);

        final isUstar = _isUstarMagic(header);
        final userName = effectivePax['uname'] ??
            (isUstar ? _readNullTerminatedString(header, 265, 32) : null);
        final groupName = effectivePax['gname'] ??
            (isUstar ? _readNullTerminatedString(header, 297, 32) : null);

        var typeFlag = TarEntryType.fromTypeFlagByte(typeFlagByte);
        // Legacy V7 archives indicate directories via a trailing slash on a
        // regular file typeflag.
        final isDirectory = typeFlag == TarEntryType.directory ||
            (typeFlag == TarEntryType.regularFile && name.endsWith('/'));
        if (isDirectory && typeFlag == TarEntryType.regularFile) {
          typeFlag = TarEntryType.directory;
        }

        _entries.add(
          TarArchiveEntry(
            name: name,
            size: entrySize,
            isDirectory: isDirectory,
            dataOffset: dataOffset,
            typeFlag: typeFlag,
            mode: mode,
            uid: uid,
            gid: gid,
            modified: modified,
            checksum: storedChecksum,
            linkName: linkName,
            userName: (userName != null && userName.isNotEmpty)
                ? userName
                : null,
            groupName: (groupName != null && groupName.isNotEmpty)
                ? groupName
                : null,
          ),
        );

        // Reset per-entry extended headers after applying them.
        pendingPaxHeaders = {};
        pendingGnuLongName = null;
        pendingGnuLongLink = null;

        // Seek directly past the entry payload (padded to 512-byte boundary)
        // without reading its content.
        offset = dataOffset + _roundUpToBlock(entrySize);
      }
    } finally {
      await raf.close();
    }
  }

  @override
  Future<List<TarArchiveEntry>> getArchiveEntries() async {
    return List.unmodifiable(_entries);
  }

  @override
  Future<List<int>> extractEntry({required TarArchiveEntry entry}) async {
    try {
      if (entry.size == 0) {
        return <int>[];
      }

      final raf = await _file.open(mode: FileMode.read);
      try {
        final fileLength = await raf.length();
        if (entry.dataOffset < 0 || entry.dataOffset + entry.size > fileLength) {
          throw TarException(
            'Entry "${entry.name}" data range '
            '[${entry.dataOffset}, ${entry.dataOffset + entry.size}) '
            'exceeds archive length ($fileLength)',
          );
        }

        await raf.setPosition(entry.dataOffset);
        final bytes = await raf.read(entry.size);
        if (bytes.length != entry.size) {
          throw TarException(
            'Unexpected EOF extracting "${entry.name}": '
            'expected ${entry.size} bytes, got ${bytes.length}',
          );
        }
        return bytes;
      } finally {
        await raf.close();
      }
    } catch (e, stackTrace) {
      stderr.writeln(
        'Error extracting TAR entry "${entry.name}": $e\n$stackTrace',
      );
      if (e is TarException) {
        rethrow;
      }
      throw TarException('Failed to extract entry "${entry.name}"', e);
    }
  }

  @override
  Future<TarArchiveEntry> findEntry({required String name}) async {
    final normalizedQuery = _stripTrailingSlash(name);

    // Try exact match first.
    for (final entry in _entries) {
      if (entry.name == name ||
          _stripTrailingSlash(entry.name) == normalizedQuery) {
        return entry;
      }
    }

    // Try relative match (suffix match on path boundary).
    for (final entry in _entries) {
      final normalizedEntry = _stripTrailingSlash(entry.name);
      if (entry.name.endsWith('/$name') ||
          normalizedEntry.endsWith('/$normalizedQuery')) {
        return entry;
      }
    }

    throw TarException('Archive entry not found: $name');
  }

  // ---------------------------------------------------------------------------
  // Private TAR binary parsing helpers
  // ---------------------------------------------------------------------------

  static int _roundUpToBlock(int size) {
    if (size <= 0) {
      return 0;
    }
    return ((size + _blockSize - 1) ~/ _blockSize) * _blockSize;
  }

  static bool _isZeroBlock(Uint8List block) {
    for (int i = 0; i < block.length; i++) {
      if (block[i] != 0) {
        return false;
      }
    }
    return true;
  }

  /// Verifies the TAR header checksum using both unsigned and legacy signed
  /// byte sums (treating the 8-byte checksum field at offsets 148..155 as
  /// ASCII spaces `0x20`).
  static bool _verifyChecksum(Uint8List header, int storedChecksum) {
    int unsignedSum = 0;
    int signedSum = 0;
    for (int i = 0; i < _blockSize; i++) {
      final int byte = (i >= 148 && i < 156) ? 0x20 : header[i];
      unsignedSum += byte;
      signedSum += byte >= 128 ? byte - 256 : byte;
    }
    return storedChecksum == unsignedSum || storedChecksum == signedSum;
  }

  /// Parses an ASCII octal field, returning `null` if the field does not
  /// contain valid octal digits.
  static int? _parseOctal(Uint8List data, int start, int length) {
    int i = start;
    final int end = start + length;

    // Skip leading spaces and NULs.
    while (i < end && (data[i] == 0x20 || data[i] == 0x00)) {
      i++;
    }
    if (i == end) {
      return null;
    }

    int value = 0;
    bool sawDigit = false;
    while (i < end) {
      final int b = data[i];
      if (b == 0x00 || b == 0x20) {
        break;
      }
      if (b < 0x30 || b > 0x37) {
        return null;
      }
      value = (value << 3) | (b - 0x30);
      sawDigit = true;
      i++;
    }
    return sawDigit ? value : null;
  }

  /// Parses a TAR numeric header field, supporting both standard ASCII octal
  /// and GNU/PAX base-256 binary encoding (high bit set on the first byte).
  static int _parseTarInt(Uint8List data, int start, int length) {
    if (length == 0) {
      return 0;
    }

    // GNU base-256 binary encoding: MSB of first byte is 1.
    if ((data[start] & 0x80) != 0) {
      final bool isNegative = (data[start] & 0x40) != 0;
      int value = isNegative ? -1 : 0;
      value = (value << 7) | (data[start] & 0x7F);
      for (int i = start + 1; i < start + length; i++) {
        value = (value << 8) | data[i];
      }
      return value;
    }

    return _parseOctal(data, start, length) ?? 0;
  }

  static bool _isUstarMagic(Uint8List header) {
    // "ustar" at offset 257..261 (covers both POSIX "ustar\0" and GNU "ustar ").
    return header[257] == 0x75 && // u
        header[258] == 0x73 && // s
        header[259] == 0x74 && // t
        header[260] == 0x61 && // a
        header[261] == 0x72; // r
  }

  static bool _isPosixUstarMagic(Uint8List header) {
    return _isUstarMagic(header) && header[262] == 0x00;
  }

  static String _readNullTerminatedString(
    Uint8List data,
    int start,
    int maxLength,
  ) {
    int end = start;
    final int limit = start + maxLength;
    while (end < limit && data[end] != 0) {
      end++;
    }
    return utf8.decode(data.sublist(start, end), allowMalformed: true);
  }

  static String _decodeCString(Uint8List bytes) {
    int end = bytes.length;
    while (end > 0 && bytes[end - 1] == 0) {
      end--;
    }
    return utf8.decode(bytes.sublist(0, end), allowMalformed: true);
  }

  static String _resolveEntryName({
    required Uint8List header,
    required Map<String, String> paxHeaders,
    required String? gnuLongName,
  }) {
    if (paxHeaders.containsKey('path')) {
      return paxHeaders['path']!;
    }
    if (gnuLongName != null) {
      return gnuLongName;
    }
    final baseName = _readNullTerminatedString(header, 0, 100);
    if (_isPosixUstarMagic(header)) {
      final prefix = _readNullTerminatedString(header, 345, 155);
      if (prefix.isNotEmpty) {
        return '$prefix/$baseName';
      }
    }
    return baseName;
  }

  static String? _resolveLinkName({
    required Uint8List header,
    required Map<String, String> paxHeaders,
    required String? gnuLongLink,
  }) {
    if (paxHeaders.containsKey('linkpath')) {
      return paxHeaders['linkpath'];
    }
    if (gnuLongLink != null) {
      return gnuLongLink;
    }
    final rawLink = _readNullTerminatedString(header, 157, 100);
    return rawLink.isNotEmpty ? rawLink : null;
  }

  static DateTime _resolveModifiedTime(
    Uint8List header,
    Map<String, String> paxHeaders,
  ) {
    if (paxHeaders.containsKey('mtime')) {
      final paxMtime = double.tryParse(paxHeaders['mtime']!);
      if (paxMtime != null) {
        return DateTime.fromMicrosecondsSinceEpoch(
          (paxMtime * 1000000).round(),
          isUtc: true,
        );
      }
    }
    final seconds = _parseTarInt(header, 136, 12);
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }

  static Future<Uint8List> _readMetadataPayload(
    RandomAccessFile raf,
    int dataOffset,
    int size,
    int fileLength,
  ) async {
    if (dataOffset + size > fileLength) {
      throw TarException(
        'TAR archive is truncated while reading extended header at offset $dataOffset',
      );
    }
    await raf.setPosition(dataOffset);
    return raf.read(size);
  }

  /// Parses POSIX.1-2001 PAX extended header records of the form:
  /// `<length> <key>=<value>\n`
  static Map<String, String> _parsePaxRecords(Uint8List bytes) {
    final result = <String, String>{};
    int pos = 0;

    while (pos < bytes.length) {
      // Find space separating length from key=value.
      int spaceIdx = pos;
      while (spaceIdx < bytes.length && bytes[spaceIdx] != 0x20) {
        spaceIdx++;
      }
      if (spaceIdx >= bytes.length) {
        break;
      }

      final lengthStr = ascii.decode(
        bytes.sublist(pos, spaceIdx),
        allowInvalid: true,
      );
      final recordLength = int.tryParse(lengthStr);
      if (recordLength == null ||
          recordLength <= 0 ||
          pos + recordLength > bytes.length) {
        break;
      }

      // Record ends with '\n' at pos + recordLength - 1.
      final contentStart = spaceIdx + 1;
      int contentEnd = pos + recordLength;
      if (contentEnd > contentStart && bytes[contentEnd - 1] == 0x0A) {
        contentEnd--;
      }

      final recordContent = utf8.decode(
        bytes.sublist(contentStart, contentEnd),
        allowMalformed: true,
      );
      final eqIdx = recordContent.indexOf('=');
      if (eqIdx > 0) {
        final key = recordContent.substring(0, eqIdx);
        final value = recordContent.substring(eqIdx + 1);
        result[key] = value;
      }

      pos += recordLength;
    }

    return result;
  }

  static String _stripTrailingSlash(String path) {
    if (path.length > 1 && path.endsWith('/')) {
      return path.substring(0, path.length - 1);
    }
    return path;
  }
}
