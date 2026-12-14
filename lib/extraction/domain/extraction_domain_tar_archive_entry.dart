/// Represents the TAR entry type flag parsed from a 512-byte TAR header.
enum TarEntryType {
  /// A regular file (`'0'` or `'\0'`).
  regularFile,

  /// A hard link (`'1'`).
  hardLink,

  /// A symbolic link (`'2'`).
  symbolicLink,

  /// A character device node (`'3'`).
  characterDevice,

  /// A block device node (`'4'`).
  blockDevice,

  /// A directory (`'5'`).
  directory,

  /// A FIFO / named pipe (`'6'`).
  fifo,

  /// A contiguous file (`'7'`).
  contiguousFile,

  /// An unknown or vendor-specific entry type flag.
  unknown;

  /// Parses a raw TAR header type flag byte into a [TarEntryType].
  static TarEntryType fromTypeFlagByte(int byte) {
    switch (byte) {
      case 0x00: // '\0' (legacy V7 regular file)
      case 0x30: // '0'
        return TarEntryType.regularFile;
      case 0x31: // '1'
        return TarEntryType.hardLink;
      case 0x32: // '2'
        return TarEntryType.symbolicLink;
      case 0x33: // '3'
        return TarEntryType.characterDevice;
      case 0x34: // '4'
        return TarEntryType.blockDevice;
      case 0x35: // '5'
        return TarEntryType.directory;
      case 0x36: // '6'
        return TarEntryType.fifo;
      case 0x37: // '7'
        return TarEntryType.contiguousFile;
      default:
        return TarEntryType.unknown;
    }
  }
}

/// Represents a file, directory, or link entry inside a TAR archive.
///
/// This class acts as a domain entity used in the [TarFile] facade pattern
/// interface to represent individual TAR archive entries and their TAR-specific
/// header metadata.
class TarArchiveEntry {
  /// The name (relative path) of the entry in the archive.
  final String name;

  /// The size of the entry payload in bytes.
  final int size;

  /// Whether this entry represents a directory.
  final bool isDirectory;

  /// The byte offset in the TAR archive where the entry's raw data begins.
  final int dataOffset;

  /// The TAR entry type flag (e.g., regular file, directory, symlink).
  final TarEntryType typeFlag;

  /// The Unix file mode / permission bits (e.g., `0644`, `0755`).
  final int mode;

  /// The numeric user ID (UID) of the entry owner.
  final int uid;

  /// The numeric group ID (GID) of the entry owner.
  final int gid;

  /// The last modification timestamp (`mtime`) of the entry in UTC.
  final DateTime modified;

  /// The TAR header checksum stored in the entry's 512-byte header block.
  final int checksum;

  /// The link target path when [typeFlag] is [TarEntryType.symbolicLink] or
  /// [TarEntryType.hardLink]; otherwise `null`.
  final String? linkName;

  /// The owner user name from USTAR/PAX headers, if present.
  final String? userName;

  /// The owner group name from USTAR/PAX headers, if present.
  final String? groupName;

  /// Creates a new [TarArchiveEntry].
  const TarArchiveEntry({
    required this.name,
    required this.size,
    required this.isDirectory,
    required this.dataOffset,
    required this.typeFlag,
    required this.mode,
    required this.uid,
    required this.gid,
    required this.modified,
    required this.checksum,
    this.linkName,
    this.userName,
    this.groupName,
  });

  @override
  String toString() {
    return 'TarArchiveEntry(name: $name, size: $size, isDirectory: $isDirectory, typeFlag: $typeFlag)';
  }
}

