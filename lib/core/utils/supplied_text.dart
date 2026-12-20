/// Text an Agent or a server supplied (server and tool names, descriptions,
/// header names, account labels): bidi controls are removed and the rest is
/// isolated, so it cannot reorder the text around it or read as another
/// address.
String isolatedSuppliedText(String text) =>
    '\u2068${text.replaceAll(_bidiControls, '')}\u2069';

final _bidiControls = RegExp('[\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]');
