// Saves a file from the web dashboard. On Android/iOS there is nothing to do
// (the dashboard is the Flutter Web part of the project).
export 'file_download_stub.dart'
    if (dart.library.js_interop) 'file_download_web.dart';
