import 'extraction_domain_tar_archive_entry.dart';

/// An abstract interface representing an opened TAR archive file.
///
/// This interface implements the **Facade** design pattern, providing a simplified
/// and unified interface for retrieving entries and extracting file content
/// without exposing the caller to the low-level 512-byte TAR header blocks,
/// USTAR/GNU/PAX extensions, and random-access offset calculations.
abstract class TarFile {
  /// Returns a list of all entries present in the TAR archive.
  Future<List<TarArchiveEntry>> getArchiveEntries();

  /// Extracts the content of the specified [entry] from the TAR archive.
  ///
  /// Reads only the requested entry's byte range using random access without
  /// extracting the entire archive. Returns a list of bytes representing the
  /// entry's content.
  ///
  /// Throws a [TarException] if the extraction fails or the entry offset/size
  /// is out of bounds.
  ///
  /// TODO(streaming): Future addition — add a streaming extraction method
  /// (e.g., `Stream<List<int>> openRead({required TarArchiveEntry entry})`)
  /// so very large archive entries can be read incrementally without buffering
  /// the entire entry in memory.
  Future<List<int>> extractEntry({required TarArchiveEntry entry});

  /// Finds an archive entry by its exact name or relative path suffix.
  ///
  /// Returns a [TarArchiveEntry] if a matching entry is found.
  /// Throws a [TarException] if no entry matches the specified [name].
  Future<TarArchiveEntry> findEntry({required String name});
}

