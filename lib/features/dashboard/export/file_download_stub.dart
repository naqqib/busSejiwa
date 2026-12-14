Future<void> downloadFile({
  required String filename,
  required List<int> bytes,
  required String mimeType,
}) async {
  throw UnsupportedError('Exporting files is only available in the web dashboard.');
}
