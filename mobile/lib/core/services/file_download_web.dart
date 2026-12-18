// file_download_web.dart — Browser Blob download helper for Excel (.xls) exports.

import 'dart:convert';
import 'dart:js_interop';

@JS('document')
external _JSDocument get _document;

@JS('URL')
external _JSUrlStatic get _urlApi;

extension type _JSDocument._(JSObject _) implements JSObject {
  external _JSAnchorElement createElement(String tagName);
  external _JSElement? get body;
}

extension type _JSElement._(JSObject _) implements JSObject {
  external void appendChild(_JSElement child);
  external void remove();
}

extension type _JSAnchorElement._(JSObject _) implements _JSElement {
  external set href(String value);
  external set download(String value);
  external _JSStyle get style;
  external void click();
}

extension type _JSStyle._(JSObject _) implements JSObject {
  external set display(String value);
}

extension type _JSUrlStatic._(JSObject _) implements JSObject {
  external String createObjectURL(_JSBlob blob);
  external void revokeObjectURL(String url);
}

@JS('Blob')
extension type _JSBlob._(JSObject _) implements JSObject {
  external factory _JSBlob(JSArray<JSAny> parts, _JSBlobOptions options);
}

extension type _JSBlobOptions._(JSObject _) implements JSObject {
  external factory _JSBlobOptions({required String type});
}

bool downloadBrowserTextFile({
  required String fileName,
  required String content,
  required String mimeType,
}) {
  try {
    final bytes = utf8.encode(content);
    final blob = _JSBlob(
      <JSAny>[bytes.toJS].toJS,
      _JSBlobOptions(type: '$mimeType;charset=utf-8'),
    );
    final url = _urlApi.createObjectURL(blob);
    final anchor = _document.createElement('a');
    anchor.href = url;
    anchor.download = fileName;
    anchor.style.display = 'none';
    _document.body?.appendChild(anchor);
    anchor.click();
    anchor.remove();
    Future<void>.delayed(const Duration(seconds: 2), () {
      _urlApi.revokeObjectURL(url);
    });
    return true;
  } catch (_) {
    return false;
  }
}
