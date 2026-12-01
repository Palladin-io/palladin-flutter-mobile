import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../l10n/generated/app_localizations.dart';
import 'agent_format.dart';

/// Free-form text input that surfaces a filtered list of built-in agent
/// types as a dropdown overlay. Mirrors the web panel's
/// `AgentTypeCombobox`:
///
/// * Typing filters the suggestions (case-insensitive substring match
///   on the localized label).
/// * Tapping a suggestion fills the field with the localized label and
///   stores the camelCase wire value for the parent.
/// * The user may also keep the freely-typed text as a custom type —
///   the wire value falls back to whatever they typed.
///
/// Selection is communicated to the parent via [onChanged]
/// `(wireValue, label)` so the sheet can preserve the canonical wire
/// value for the API call while showing the friendly label in the
/// input.
class AgentTypeAutocomplete extends StatefulWidget {
  const AgentTypeAutocomplete({
    super.key,
    required this.controller,
    required this.onChanged,
  });

  final TextEditingController controller;

  /// Fired whenever the wire value changes — either because the user
  /// picked a suggestion (wireValue = preset value, label = localized
  /// label) or typed free text (wireValue = label = raw text).
  final void Function(String wireValue, String label) onChanged;

  @override
  State<AgentTypeAutocomplete> createState() => _AgentTypeAutocompleteState();
}

class _AgentTypeAutocompleteState extends State<AgentTypeAutocomplete> {
  final LayerLink _link = LayerLink();
  final FocusNode _focus = FocusNode();
  OverlayEntry? _overlay;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_handleFocusChange);
    widget.controller.addListener(_handleTextChange);
  }

  @override
  void dispose() {
    _hideOverlay();
    _focus
      ..removeListener(_handleFocusChange)
      ..dispose();
    widget.controller.removeListener(_handleTextChange);
    super.dispose();
  }

  void _handleFocusChange() {
    if (_focus.hasFocus) {
      _showOverlay();
    } else {
      // Defer hide so a tap on a suggestion is still registered.
      Future<void>.delayed(const Duration(milliseconds: 120), _hideOverlay);
    }
  }

  void _handleTextChange() {
    widget.onChanged(widget.controller.text, widget.controller.text);
    if (_focus.hasFocus) {
      _refreshOverlay();
    }
  }

  void _showOverlay() {
    if (_overlay != null) return;
    _overlay = OverlayEntry(builder: _buildOverlay);
    Overlay.of(context, rootOverlay: true).insert(_overlay!);
  }

  void _refreshOverlay() => _overlay?.markNeedsBuild();

  void _hideOverlay() {
    _overlay?.remove();
    _overlay = null;
  }

  void _selectOption({required String wireValue, required String label}) {
    widget.controller
      ..text = label
      ..selection = TextSelection.collapsed(offset: label.length);
    widget.onChanged(wireValue, label);
    _focus.unfocus();
    _hideOverlay();
  }

  List<({String value, String label})> _filteredOptions(AppLocalizations l10n) {
    final query = widget.controller.text.trim().toLowerCase();
    final options = agentTypeOptions(l10n);
    if (query.isEmpty) return options;
    return options
        .where((opt) => opt.label.toLowerCase().contains(query))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final l10n = AppLocalizations.of(context)!;

    final field = CompositedTransformTarget(
      link: _link,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.inputFill(brightness),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.inputBorder(brightness)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.fieldGap),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: widget.controller,
                focusNode: _focus,
                style: TextStyle(
                  color: AppColors.inputText(brightness),
                  fontSize: 14,
                ),
                cursorColor: AppColors.inputText(brightness),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  isCollapsed: true,
                  hintText: l10n.agentTypePlaceholder,
                  hintStyle: TextStyle(
                    color: AppColors.inputHint(brightness),
                    fontSize: 14,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: AppSpacing.cardPadding,
                  ),
                ),
                textInputAction: TextInputAction.next,
              ),
            ),
            Icon(
              Icons.expand_more,
              size: 18,
              color: AppColors.onSurfaceSubtle(brightness),
            ),
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.agentTypeLabel,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppColors.onSurfaceMuted(brightness),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        field,
      ],
    );
  }

  Widget _buildOverlay(BuildContext overlayContext) {
    final brightness = Theme.of(context).brightness;
    final l10n = AppLocalizations.of(context)!;
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.attached) {
      return const SizedBox.shrink();
    }
    // The leader is the input box, below the label.
    final size = _link.leaderSize ?? renderBox.size;
    final filtered = _filteredOptions(l10n);
    if (filtered.isEmpty) return const SizedBox.shrink();

    return Positioned(
      width: size.width,
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        offset: Offset(0, size.height + 4),
        child: Material(
          elevation: 0,
          color: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(maxHeight: 220),
            decoration: BoxDecoration(
              color: AppColors.modalBackground(brightness),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.cardBorder(brightness)),
              boxShadow: [
                BoxShadow(
                  color: AppColors.dropdownShadow(brightness),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              shrinkWrap: true,
              itemCount: filtered.length,
              itemBuilder: (_, index) {
                final option = filtered[index];
                return InkWell(
                  onTap: () => _selectOption(
                    wireValue: option.value,
                    label: option.label,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.cardPadding,
                      vertical: AppSpacing.cardGap,
                    ),
                    child: Text(
                      option.label,
                      style: TextStyle(
                        color: AppColors.onSurface(brightness),
                        fontSize: 13,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
