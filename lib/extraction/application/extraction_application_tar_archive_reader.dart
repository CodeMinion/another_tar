import 'package:universal_io/io.dart';

import '../domain/extraction_domain_tar_file.dart';
import '../infrastructure/extraction_infrastructure_tar_file_impl.dart';

/// The entry-point class for accessing TAR archives.
///
/// This class implements the **Factory Method** design pattern, providing static
/// methods to open a TAR archive and return a [TarFile] instance.
///
/// Currently supports uncompressed plain TAR archives (`.tar`) using
/// random-access seeking.
///
/// TODO(gzip): Future addition — detect gzipped TAR archives (`.tar.gz` / `.tgz`,
/// magic bytes `0x1F 0x8B`) here and dispatch to a streaming `GZipCodec`-backed
/// [TarFile] implementation using the Strategy pattern.
class TarArchiveReader {
  /// Opens the TAR archive at the specified [filePath].
  ///
  /// Returns a [TarFile] instance that can be used to read and extract files.
  /// Throws a [TarException] if the file cannot be opened, is not a valid TAR
  /// archive, or fails header parsing.
  static Future<TarFile> open(String filePath) {
    return TarFileImpl.open(filePath);
  }

  /// Opens the TAR archive from the specified universal_io [file].
  ///
  /// This method implements the **Factory Method** design pattern.
  ///
  /// Returns a [TarFile] instance that can be used to read and extract files.
  /// Throws a [TarException] if the file cannot be opened, is not a valid TAR
  /// archive, or fails header parsing.
  static Future<TarFile> openFile({required File file}) {
    return TarFileImpl.openFile(file);
  }

  /// Opens the TAR archive from the specified universal_io [uri].
  ///
  /// This method implements the **Factory Method** design pattern.
  ///
  /// Returns a [TarFile] instance that can be used to read and extract files.
  /// Throws a [TarException] if the URI cannot be opened, is not a valid TAR
  /// archive, or fails header parsing.
  static Future<TarFile> openUri({required Uri uri}) {
    return TarFileImpl.openUri(uri);
  }
}

