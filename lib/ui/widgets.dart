// The building blocks of the previous app's screens, redrawn to the same
// sizes: its buttons, its 56-high top bar, its keypad keys, its toasts.
import 'package:flutter/material.dart';

import '../services/services.dart';
import 'theme.dart';

enum _Kind { plain, filled, text }

/// A button as the previous app drew it (Android "Material Components"):
/// capital letters, slightly rounded corners, and 6 units of empty space above
/// and below the coloured part inside the height it is given.
class PosButton extends StatelessWidget {
  const PosButton(
    this.label, {
    super.key,
    required this.onTap,
    this.height = 48,
    this.width,
    Color? fill,
    this.stroke,
    Color? textColor,
    this.fontSize = 14,
    this.bold = false,
    this.padding = 16,
    this.caps = true,
  }) : _fill = fill,
       _textColor = textColor,
       _kind = _Kind.plain;

  /// Filled, like "CHARGE →". The text is white on the colour in both themes.
  const PosButton.filled(
    this.label, {
    super.key,
    required this.onTap,
    Color? color,
    this.height = 48,
    this.width,
    Color? textColor,
    this.fontSize = 14,
    this.bold = false,
    this.padding = 16,
    this.caps = true,
  }) : _fill = color,
       _textColor = textColor,
       stroke = null,
       _kind = _Kind.filled;

  /// Text only, like "HISTORY" and "← BACK".
  const PosButton.text(
    this.label, {
    super.key,
    required this.onTap,
    Color? textColor,
    this.height = 48,
    this.width,
    this.fontSize = 14,
    this.bold = false,
    this.padding = 8,
    this.caps = true,
  }) : _fill = null,
       _textColor = textColor,
       stroke = null,
       _kind = _Kind.text;

  final String label;
  final VoidCallback? onTap;
  final double height;
  final double? width;
  final Color? _fill;
  final Color? stroke;
  final Color? _textColor;
  final _Kind _kind;
  final double fontSize;
  final bool bold;
  final double padding;
  final bool caps;

  // Worked out when drawn, so they follow the theme in use.
  Color? get fill => _fill ?? (_kind == _Kind.filled ? C.accent : null);
  Color get textColor =>
      _textColor ??
      switch (_kind) {
        _Kind.filled => C.onFill,
        _Kind.text => C.accent,
        _Kind.plain => _fill != null ? C.onFill : C.text,
      };

  @override
  Widget build(BuildContext context) {
    final fill = this.fill, textColor = this.textColor;
    final off = onTap == null;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
      side: stroke == null ? BorderSide.none : BorderSide(color: stroke!),
    );
    final button = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Material(
        color: fill == null
            ? Colors.transparent
            : (off ? fill.withValues(alpha: 0.38) : fill),
        elevation: fill != null && stroke == null && !off ? 2 : 0,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: onTap,
          child: Container(
            alignment: Alignment.center,
            constraints: const BoxConstraints(minWidth: 64),
            padding: EdgeInsets.symmetric(horizontal: padding),
            child: Text(
              caps ? label.toUpperCase() : label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                color: off ? textColor.withValues(alpha: 0.5) : textColor,
                fontSize: fontSize,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                letterSpacing: fontSize * 0.0893,
              ),
            ),
          ),
        ),
      ),
    );
    return SizedBox(
      height: height,
      width: width,
      child: width == null ? IntrinsicWidth(child: button) : button,
    );
  }
}

/// Switches between the light and the dark theme. The choice stays on the
/// tablet; until one is made, the app follows the tablet's own setting.
class ThemeToggle extends StatelessWidget {
  const ThemeToggle({super.key});

  @override
  Widget build(BuildContext context) {
    final light = C.isLight;
    return IconButton(
      tooltip: light ? 'Dark theme' : 'Light theme',
      onPressed: () =>
          themeChoice.value = light ? ThemeMode.dark : ThemeMode.light,
      icon: Icon(
        light ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
        color: C.text2,
        size: 22,
      ),
    );
  }
}

/// The bar across the top of every screen: 56 high, on the lighter dark.
class PosTopBar extends StatelessWidget {
  const PosTopBar({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 56,
      color: C.surface,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(children: children),
    );
  }
}

/// "● Device Connected" / "○ Device Disconnected".
class DeviceStatusText extends StatelessWidget {
  const DeviceStatusText({super.key, required this.reader, this.size = 13});
  final FingerReader reader;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ReaderStatus>(
      valueListenable: reader.status,
      builder: (context, status, _) {
        final on = status == ReaderStatus.connected;
        return Text(
          on ? '● Device Connected' : '○ Device Disconnected',
          style: TextStyle(color: on ? C.green : C.red, fontSize: size),
        );
      },
    );
  }
}

/// One key of a number pad. The big pad uses 80x72 with a margin of 4, the
/// small card-number pad 58x52 with a margin of 3, as before.
class PadKey extends StatelessWidget {
  const PadKey(
    this.label, {
    super.key,
    required this.onTap,
    this.small = false,
    Color? fill,
    Color? textColor,
  }) : _fill = fill,
       _textColor = textColor;
  final String label;
  final VoidCallback? onTap;
  final bool small;
  final Color? _fill;
  final Color? _textColor;

  // Worked out when drawn, so they follow the theme in use.
  Color get fill => _fill ?? C.surface;
  Color get textColor => _textColor ?? C.text;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
      side: BorderSide(color: C.surfaceVariant),
    );
    return Padding(
      padding: EdgeInsets.all(small ? 3 : 4),
      child: SizedBox(
        width: small ? 58 : 80,
        height: small ? 52 : 72,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Material(
            color: fill,
            shape: shape,
            child: InkWell(
              customBorder: shape,
              onTap: onTap,
              child: Center(
                child: Text(
                  label,
                  style: TextStyle(
                    color: textColor,
                    fontSize: small ? 18 : 24,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A grid of keys, three across.
class PadGrid extends StatelessWidget {
  const PadGrid({super.key, required this.keys});
  final List<Widget> keys;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < keys.length; i += 3)
          Row(mainAxisSize: MainAxisSize.min, children: keys.sublist(i, i + 3)),
      ],
    );
  }
}

/// A card as the lists used them: lighter dark, corners of 8.
class PosCard extends StatelessWidget {
  const PosCard({
    super.key,
    required this.child,
    this.onTap,
    this.radius = 8,
    this.padding = const EdgeInsets.all(16),
    this.margin = const EdgeInsets.only(bottom: 8),
  });
  final Widget child;
  final VoidCallback? onTap;
  final double radius;
  final EdgeInsets padding;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin,
      child: Material(
        color: C.surface,
        elevation: 2,
        borderRadius: BorderRadius.circular(radius),
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// The notice that a newer build is ready. New (the old app could not update
/// itself); drawn with the app's own blue.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.updater});
  final AppUpdater updater;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UpdateState>(
      valueListenable: updater.state,
      builder: (context, state, _) {
        if (state.stage == UpdateStage.none) return const SizedBox.shrink();
        final version = state.info.latest;
        final String text;
        Widget? action;
        switch (state.stage) {
          case UpdateStage.downloading:
            text =
                'Downloading version $version... '
                '${(state.progress * 100).round()}%';
            action = SizedBox(
              width: 160,
              height: 4,
              child: LinearProgressIndicator(
                value: state.progress > 0 ? state.progress : null,
                backgroundColor: Colors.white24,
                color: C.onFill,
              ),
            );
          case UpdateStage.ready:
            text = 'Version $version downloaded. Tap Install when asked.';
            action = _button('Install', updater.downloadAndInstall);
          case UpdateStage.failed:
            text = state.error;
            action = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _button('Try Again', updater.downloadAndInstall),
                _button('Open Link', updater.openLink),
              ],
            );
          default:
            text = state.info.message.isEmpty
                ? 'A new version ($version) is available.'
                : 'New version $version: ${state.info.message}';
            action = _button('Update Now', updater.downloadAndInstall);
        }
        return Container(
          height: 44,
          color: C.accent,
          padding: const EdgeInsets.only(left: 16, right: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: C.onFill,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              action,
            ],
          ),
        );
      },
    );
  }

  static Widget _button(String label, VoidCallback onTap) => PosButton(
    label,
    onTap: onTap,
    height: 44,
    stroke: C.onFill,
    textColor: C.onFill,
    fontSize: 12,
    bold: true,
  );
}

/// A short message at the bottom of the screen, as Android's toast was.
void showToast(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message, textAlign: TextAlign.center),
        duration: const Duration(milliseconds: 3500),
        width: 420,
      ),
    );
}

/// The app's message box. When the on-screen keyboard is up (it covers about
/// half of a tablet held sideways) the box's text and fields scroll inside it,
/// so nothing spills over the buttons, which always stay in view; the box
/// also moves closer to the edges to make room.
Widget _box(
  BuildContext ctx, {
  required String title,
  required Widget content,
  required double maxWidth,
  required List<Widget> actions,
}) {
  final keyboardUp = MediaQuery.viewInsetsOf(ctx).bottom > 0;
  return AlertDialog(
    scrollable: true,
    insetPadding: EdgeInsets.symmetric(
      horizontal: 40,
      vertical: keyboardUp ? 6 : 24,
    ),
    titlePadding: keyboardUp ? const EdgeInsets.fromLTRB(24, 14, 24, 0) : null,
    contentPadding: keyboardUp
        ? const EdgeInsets.fromLTRB(24, 10, 24, 4)
        : null,
    actionsPadding: keyboardUp ? const EdgeInsets.fromLTRB(24, 0, 16, 6) : null,
    title: Text(title),
    content: ConstrainedBox(
      constraints: BoxConstraints(minWidth: 280, maxWidth: maxWidth),
      child: content,
    ),
    actions: actions,
  );
}

/// A message box like [askYesNo] with more than two answers. Returns the
/// index of the button pressed (buttons are listed left to right), or null.
Future<int?> askChoice(
  BuildContext context, {
  required String title,
  required Widget content,
  required List<String> buttons,
  bool dismissible = false,
}) {
  return showDialog<int>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: dismissible,
    builder: (ctx) => _box(
      ctx,
      title: title,
      content: content,
      maxWidth: 460,
      actions: [
        for (var i = 0; i < buttons.length; i++)
          TextButton(
            onPressed: () => Navigator.pop(ctx, i),
            child: Text(buttons[i].toUpperCase()),
          ),
      ],
    ),
  );
}

/// A message box in the old app's style: title, text, buttons at the right in
/// capital letters.
Future<bool> askYesNo(
  BuildContext context, {
  required String title,
  required Widget content,
  required String yes,
  String no = 'Cancel',
  bool dismissible = false,
}) async {
  final answer = await showDialog<bool>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: dismissible,
    builder: (ctx) => _box(
      ctx,
      title: title,
      content: content,
      maxWidth: 420,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(no.toUpperCase()),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(yes.toUpperCase()),
        ),
      ],
    ),
  );
  return answer ?? false;
}
