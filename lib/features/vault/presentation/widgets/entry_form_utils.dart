import 'dart:convert';

import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/entities/bank_account_payload.dart';
import '../../domain/entities/custom_field.dart';
import '../../domain/entities/sign_in_method.dart';
import '../../domain/entities/entry_entity.dart';
import '../../domain/exceptions/entry_exceptions.dart';
import '../../../../core/url/credential_host.dart';

/// Pure helper functions shared by Add Entry and Edit Entry pages.
///
/// These were previously copy-pasted 1:1 between `add_entry_page.dart`
/// and `entry_detail_page.dart`. None of them touches widget state — they
/// either map raw text into a domain value or pick a localized string for
/// a given error kind. Keeping them here means both pages compute URL
/// validation, payload shape and error copy from a single source of truth.
class EntryFormUtils {
  EntryFormUtils._();

  /// Returns `true` when [raw] is empty (URL is optional) or when it
  /// parses into a host with at least one dot, the literal `localhost`,
  /// or a bare IPv4/IPv6 address. Used by both forms to decide whether
  /// to block the save action and surface the validation error.
  static bool isValidUrl(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return true;
    final host = credentialHost(text) ?? '';
    return host.isNotEmpty &&
        (host == 'localhost' ||
            host.contains('.') ||
            RegExp(r'^\[?[\da-fA-F:]+\]?$').hasMatch(host));
  }

  /// Pulls just the host out of a URL the user typed in. Returns null
  /// when the input is blank or has no usable host. Falls back to a
  /// scheme-stripped first segment when [Uri.parse] cannot recognize the
  /// authority (e.g. `example.com/path` without scheme).
  static String? extractDomain(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    try {
      final uri = Uri.parse(trimmed);
      if (uri.hasAuthority && uri.host.isNotEmpty) return uri.host;
    } on FormatException {
      // fall through to the scheme-strip fallback below
    }
    final withoutScheme = trimmed.replaceFirst(
      RegExp(r'^[a-zA-Z][a-zA-Z0-9+\-.]*://'),
      '',
    );
    final firstSegment = withoutScheme.split('/').first;
    return firstSegment.isEmpty ? null : firstSegment;
  }

  /// Builds the plaintext payload map (blob schema v2) for the given entry
  /// [type] from the already-trimmed text values plus any custom [fields].
  /// The result is what the cubit will encrypt on-device before sending to
  /// the API.
  ///
  /// [credentialTotp] preserves the native TOTP configuration or imported
  /// `otpauth://` URI without migrating its stable `credential.totp` identity.
  static Map<String, dynamic> buildPayload({
    required EntryType type,
    String value = '',
    String username = '',
    String password = '',
    String url = '',
    String notes = '',
    List<CustomField> fields = const [],
    String script = '',
    ScriptInterpreter interpreter = ScriptInterpreter.bash,
    List<ScriptRef> refs = const [],
    String scriptDescription = '',
    List<ScriptParameterDefinition> scriptParameters = const [],
    bool returnResultToAgent = true,
    Object? credentialTotp,
    String cardholderName = '',
    String cardNumber = '',
    String cvv = '',
    String expiryMonth = '',
    String expiryYear = '',
    String billingAddress = '',
    String iban = '',
    String accountHolder = '',
    String bankName = '',
    String bic = '',
  }) {
    String? orNull(String raw) => raw.isEmpty ? null : raw;
    final urlOrNull = url.trim().isEmpty ? null : url.trim();
    final notesOrNull = notes.trim().isEmpty ? null : notes.trim();
    return switch (type) {
      EntryType.key => KeyPayload(
        value: value.trim(),
        url: urlOrNull,
        notes: notesOrNull,
        fields: fields,
      ).toJson(),
      EntryType.credential => CredentialPayload(
        username: username.trim(),
        password: password.trim(),
        url: urlOrNull,
        notes: notesOrNull,
        totp: credentialTotp,
        fields: fields,
      ).toJson(),
      EntryType.script => ScriptPayload(
        script: script.trim(),
        interpreter: interpreter,
        notes: notesOrNull,
        refs: refs,
        fields: fields,
        execution: ScriptExecutionMetadata(
          description: scriptDescription.trim(),
          parameters: scriptParameters,
          returnResultToAgent: returnResultToAgent,
        ),
      ).toJson(),
      EntryType.creditCard => CreditCardPayload(
        cardholderName: cardholderName.trim(),
        cardNumber: cardNumber.replaceAll(RegExp(r'[ -]'), ''),
        cvv: cvv.trim().isEmpty ? null : cvv.trim(),
        expiryMonth: expiryMonth,
        expiryYear: expiryYear,
        billingAddress: billingAddress.trim().isEmpty
            ? null
            : billingAddress.trim(),
        notes: notesOrNull,
        fields: fields,
      ).toJson(),
      EntryType.bankAccount => BankAccountPayload(
        iban: Iban.normalize(iban),
        accountHolder: orNull(accountHolder.trim()),
        bankName: orNull(bankName.trim()),
        bic: orNull(Bic.normalize(bic)),
        notes: notesOrNull,
        fields: fields,
      ).toJson(),
      // Passkey edits keep the stored payload; see PasskeyPayload.withNotes.
      EntryType.passkey || EntryType.unsupported => throw const FormatException(
        'Unsupported Entry type',
      ),
    };
  }

  /// Returns `true` when the user can submit the form: label is non-empty
  /// and the type-specific required field(s) are non-empty.
  static bool canSubmit({
    required EntryType type,
    required String label,
    String value = '',
    String username = '',
    String password = '',
    List<CustomField> fields = const [],
    String script = '',
    String description = '',
    List<ScriptRef> refs = const [],
    List<ScriptParameterDefinition> scriptParameters = const [],
    String cardholderName = '',
    String cardNumber = '',
    String cvv = '',
    String expiryMonth = '',
    String expiryYear = '',
    String iban = '',
    String bic = '',
  }) {
    if (label.trim().isEmpty) return false;
    return switch (type) {
      EntryType.key => value.trim().isNotEmpty,
      EntryType.credential =>
        (username.trim().isNotEmpty && password.trim().isNotEmpty) ||
            SignInMethodField.methods(
              entryType: type,
              fields: fields,
            ).isNotEmpty,
      EntryType.script =>
        script.trim().isNotEmpty &&
            description.trim().isNotEmpty &&
            _validScriptDefinitions(description, refs, scriptParameters),
      EntryType.creditCard =>
        cardholderName.trim().isNotEmpty &&
            (cvv.trim().isEmpty || RegExp(r'^\d{3,4}$').hasMatch(cvv.trim())) &&
            RegExp(
              r'^\d{12,19}$',
            ).hasMatch(cardNumber.replaceAll(RegExp(r'[ -]'), '')) &&
            RegExp(r'^(0[1-9]|1[0-2])$').hasMatch(expiryMonth) &&
            RegExp(r'^\d{4}$').hasMatch(expiryYear),
      EntryType.bankAccount =>
        Iban.isValid(Iban.normalize(iban)) &&
            (bic.trim().isEmpty || Bic.isValid(Bic.normalize(bic))),
      EntryType.passkey => true,
      EntryType.unsupported => false,
    };
  }

  static bool _validScriptDefinitions(
    String description,
    List<ScriptRef> refs,
    List<ScriptParameterDefinition> parameters,
  ) {
    if (refs.length > 64 || parameters.length > 32) return false;
    final environmentNames = <String>{};
    for (final ref in refs) {
      if (!isAllowedScriptReferenceEnvironment(ref.env) ||
          !isScriptReferenceFieldId(ref.field) ||
          ref.entryId.isEmpty ||
          !environmentNames.add(ref.env.toUpperCase())) {
        return false;
      }
    }
    try {
      ScriptExecutionMetadata(
        description: description,
        parameters: parameters,
        returnResultToAgent: false,
      ).validate();
      return true;
    } on FormatException {
      return false;
    }
  }

  /// Soft ceiling on the plaintext payload in bytes. The backend caps the
  /// encrypted blob at 64 KiB; base64 inflates ciphertext by ~4/3, so the
  /// plaintext must stay under ~48 KiB to leave headroom for the envelope.
  static const int maxPayloadBytes = 48 * 1024;

  /// UTF-8 byte length of the JSON-encoded [payload] — what gets encrypted.
  static int payloadBytes(Map<String, dynamic> payload) =>
      utf8.encode(jsonEncode(payload)).length;

  /// True when [payload] fits under [maxPayloadBytes].
  static bool isPayloadWithinLimit(Map<String, dynamic> payload) =>
      payloadBytes(payload) <= maxPayloadBytes;

  /// Maps an [EntryErrorKind] to a localized error string. Used directly
  /// under the save button on both Add Entry and Edit Entry forms.
  static String errorMessage(AppLocalizations l10n, EntryErrorKind kind) =>
      switch (kind) {
        EntryErrorKind.notFound => l10n.entryErrorNotFound,
        EntryErrorKind.forbidden => l10n.entryErrorForbidden,
        EntryErrorKind.validation => l10n.entryErrorValidation,
        EntryErrorKind.cryptoFailure => l10n.entryErrorCrypto,
        EntryErrorKind.networkError => l10n.errorCannotConnectToServer,
        EntryErrorKind.legacyFormat => l10n.entryErrorLegacyFormat,
        EntryErrorKind.unknown => l10n.entryErrorUnknown,
      };
}
