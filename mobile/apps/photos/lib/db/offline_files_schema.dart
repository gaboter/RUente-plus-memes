const offlineFileKeyMapTable = 'offline_file_key_map';
const offlineFileKeyLocalIdColumn = 'local_id';
const offlineFileKeyIntIdColumn = 'local_int_id';

const imageTextTable = 'image_text';
const imageTextIntIdColumn = 'local_int_id';
const imageTextTextColumn = 'text';

/// Text read on pictures; empty when there is none.
const createImageTextTable =
    '''
CREATE TABLE IF NOT EXISTS $imageTextTable (
  $imageTextIntIdColumn INTEGER PRIMARY KEY NOT NULL,
  $imageTextTextColumn TEXT NOT NULL
);
''';

const createOfflineFileKeyMapTable =
    '''
CREATE TABLE IF NOT EXISTS $offlineFileKeyMapTable (
  $offlineFileKeyIntIdColumn INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
  $offlineFileKeyLocalIdColumn TEXT NOT NULL UNIQUE
);
''';
