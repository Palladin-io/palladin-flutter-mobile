import 'package:flutter/material.dart';

/// Makes a short text or avatar inside a card open what it names. The child
/// keeps its own style; ink and keyboard focus stay visible on any card.
class InlineLink extends StatelessWidget {
  const InlineLink({super.key, required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    link: true,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: child,
      ),
    ),
  );
}
