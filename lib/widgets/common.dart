import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';

void say(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Runs a native call and shows its error message if it fails.
Future<T?> attempt<T>(BuildContext context, Future<T> Function() action) async {
  try {
    return await action();
  } on PlatformException catch (e) {
    if (context.mounted) say(context, e.message ?? 'Something went wrong.');
    return null;
  }
}

class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
        child: Semantics(
          header: true,
          child: Text(text, style: Theme.of(context).textTheme.headlineMedium),
        ),
      );
}

/// A bottom-sheet list of formats. Returns null when dismissed.
Future<Spec?> pickSpec(
  BuildContext context, {
  required String title,
  required Spec current,
  List<Spec> choices = Spec.choices,
}) =>
    showModalBottomSheet<Spec>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(title, style: Theme.of(context).textTheme.titleMedium),
              ),
              for (final s in choices)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  title: Text(s.label),
                  trailing: s == current ? const Icon(Icons.check) : null,
                  selected: s == current,
                  onTap: () => Navigator.pop(context, s),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );

/// A bottom-sheet list of named values. Returns the chosen key, or null when dismissed.
Future<String?> pickOption(
  BuildContext context, {
  required String title,
  required Map<String, String> options,
  required String current,
  String? note,
}) =>
    showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(title, style: Theme.of(context).textTheme.titleMedium),
              ),
              if (note != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text(
                    note,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
              for (final e in options.entries)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  title: Text(e.value),
                  trailing: e.key == current ? const Icon(Icons.check) : null,
                  selected: e.key == current,
                  onTap: () => Navigator.pop(context, e.key),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
