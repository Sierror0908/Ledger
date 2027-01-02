part of 'main.dart';

/// A 24 dp glyph plus its gap shares the preferences divider inset.
class _SettingsGlyph extends StatelessWidget {
  const _SettingsGlyph(this.icon, this.ink, {super.key});
  final IconData icon;
  final Color ink;
  @override
  Widget build(BuildContext context) {
    final shade = switch (icon) {
      Icons.dashboard_outlined ||
      LucideIcons.book_open ||
      LucideIcons.list_checks ||
      LucideIcons.circle_play ||
      LucideIcons.globe => const Color(0xff356cb2),
      Icons.check_rounded ||
      LucideIcons.arrow_right_left ||
      Icons.mic_none_rounded ||
      LucideIcons.mic ||
      LucideIcons.image ||
      LucideIcons.hard_drive => const Color(0xff167969),
      LucideIcons.palette ||
      LucideIcons.laptop ||
      LucideIcons.sparkles => const Color(0xff8057ae),
      LucideIcons.bell_ring ||
      LucideIcons.bell ||
      LucideIcons.lightbulb => const Color(0xffaa611a),
      _ => null,
    };
    final tone = shade == null
        ? ink
        : context.dark
        ? mix(shade, Colors.white, .42)
        : shade;
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: tone.withValues(alpha: context.dark ? .15 : .085),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Icon(icon, size: 16.5, color: tone),
    );
  }
}

/// Shared typography for settings that need a short disclosure under a switch.
class _ServiceRow extends StatelessWidget {
  const _ServiceRow(
    this.title,
    this.tap, {
    this.icon,
    this.leading,
    this.iconKey,
    this.titleAction,
    this.trailing,
    this.detail = '',
    this.value = '',
    this.on,
    this.busy = false,
    this.hold,
    this.chevron = true,
    this.secondary = false,
    super.key,
  });
  final String title, detail, value;
  final Widget? leading, titleAction, trailing;
  final IconData? icon;
  final Key? iconKey;
  final VoidCallback? tap, hold;
  final bool? on;
  final bool busy, chevron, secondary;

  @override
  Widget build(BuildContext context) {
    final muted = tap == null && !busy && on != null;
    final ink = muted ? context.text.withValues(alpha: .57) : context.text;
    final style = type(16.1, color: ink, weight: FontWeight.w500);
    final endStyle = type(
      14.8,
      color: context.secondary,
      weight: secondary ? FontWeight.w400 : FontWeight.w500,
    );
    final interactive = tap != null || hold != null || busy || on != null;
    final hasTitleAction = titleAction != null;
    final spokenTitle = context.uiLabel(title);
    final text = Text(spokenTitle, style: style);
    final label = !hasTitleAction
        ? text
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: on != null
                    ? ExcludeSemantics(child: text)
                    : Semantics(
                        container: true,
                        button: interactive,
                        enabled: interactive
                            ? !busy && (tap != null || hold != null)
                            : null,
                        onTap: busy ? null : tap,
                        onLongPress: busy ? null : hold,
                        child: text,
                      ),
              ),
              Semantics(
                container: true,
                explicitChildNodes: true,
                child: titleAction!,
              ),
            ],
          );
    final vertical = detail.isNotEmpty
        ? 10.0
        : !hasTitleAction
        ? 9.0
        : 3.75;
    final showValue = value.isNotEmpty && on == null;

    // The value belongs to the whole row, including any wrapped description.
    // Give it up to half of the text area, leaving the rest for the caption.
    Widget contents() {
      final caption = detail.isEmpty
          ? label
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                label,
                const SizedBox(height: 2.5),
                Text(
                  detail,
                  style: type(13, color: context.secondary, height: 1.385),
                ),
              ],
            );
      if (!showValue) return caption;
      final status = Text(
        context.uiLabel(value),
        style: endStyle,
        textAlign: detail.isEmpty ? TextAlign.start : TextAlign.end,
      );
      if (detail.isEmpty) {
        // A long provider, account or model name can use its own line.
        return OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          spacing: 10,
          overflowSpacing: 3,
          overflowAlignment: OverflowBarAlignment.start,
          children: [label, status],
        );
      }
      return LayoutBuilder(
        builder: (ctx, box) => Row(
          children: [
            Expanded(child: caption),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: (box.maxWidth - 8) / 2),
              child: status,
            ),
          ],
        ),
      );
    }

    Widget toggleControl() {
      final control = Opacity(
        opacity: muted ? .64 : 1,
        child: _Toggle(on!, busy: busy),
      );
      if (!hasTitleAction) return control;
      return Semantics(
        container: true,
        label: spokenTitle,
        toggled: on,
        enabled: !busy && tap != null,
        onTap: busy ? null : tap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Align(
            widthFactor: 1,
            heightFactor: 1,
            alignment: Alignment.centerRight,
            child: control,
          ),
        ),
      );
    }

    final detector = GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: hasTitleAction,
      onTap: busy ? null : tap,
      onLongPress: busy ? null : hold,
      child: Container(
        constraints: const BoxConstraints(minHeight: 55.5),
        padding: EdgeInsets.fromLTRB(
          16,
          vertical,
          icon == null && leading == null ? 18 : 16,
          vertical,
        ),
        child: Row(
          children: [
            if (leading != null || icon != null) ...[
              ExcludeSemantics(
                child: leading ?? _SettingsGlyph(icon!, ink, key: iconKey),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(child: contents()),
            if (trailing != null ||
                on != null ||
                busy ||
                (tap != null && chevron))
              SizedBox(width: showValue ? 4 : 8),
            if (on != null)
              toggleControl()
            else if (busy)
              SizedBox.square(
                dimension: 24,
                child: Center(
                  child: SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.15,
                      semanticsLabel: context.english ? 'Loading' : '加载中',
                    ),
                  ),
                ),
              )
            else ...[
              if (trailing != null)
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 24),
                  child: trailing,
                ),
              if (chevron && tap != null) ...[
                SizedBox(
                  width: 24,
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: context.secondary.withValues(alpha: .8),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );

    if (hasTitleAction) {
      return Semantics(
        container: true,
        explicitChildNodes: true,
        child: detector,
      );
    }

    return Semantics(
      button: interactive,
      enabled: interactive ? !busy && (tap != null || hold != null) : null,
      toggled: on,
      child: detector,
    );
  }
}

/// A persisted choice on a settings page. Keep the same alignment and
/// selected semantics across the language, lock and speech pages.
class _PreferenceChoice extends StatelessWidget {
  const _PreferenceChoice(
    this.title,
    this.choose,
    this.selected, {
    this.detail = '',
    this.icon,
    this.busy = false,
    super.key,
  });
  final String title, detail;
  final IconData? icon;
  final VoidCallback choose;
  final bool selected, busy;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    inMutuallyExclusiveGroup: true,
    child: _ServiceRow(
      title,
      choose,
      icon: icon,
      detail: detail,
      busy: busy,
      chevron: false,
      // A change of selection must never reflow the description.
      trailing: AnimatedSwitcher(
        duration: _ControlMotion.of(context, _ControlMotion.choice),
        reverseDuration: Duration.zero,
        switchInCurve: _ControlMotion.curve,
        child: selected
            ? Icon(Icons.check_rounded, color: context.link, size: 23)
            : const SizedBox.shrink(),
      ),
    ),
  );
}

class _ChoiceItem extends StatelessWidget {
  const _ChoiceItem(
    this.title,
    this.description,
    this.selected,
    this.choose, {
    this.mark,
    super.key,
  });
  final String title, description;
  final bool selected;
  final VoidCallback choose;
  final Widget? mark;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: GestureDetector(
      onTap: choose,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: BoxConstraints(minHeight: description.isEmpty ? 54 : 72),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? context.text.withValues(alpha: context.dark ? .09 : .065)
              : null,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            if (mark != null) ...[mark!, const SizedBox(width: 17)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: type(
                      description.isEmpty ? 16 : 17.3,
                      weight: selected || description.isNotEmpty
                          ? strong
                          : FontWeight.w500,
                      height: 1.28,
                    ),
                  ),
                  if (description.isNotEmpty) ...[
                    const SizedBox(height: 2.5),
                    Text(
                      description,
                      style: type(13.2, height: 1.38, color: context.secondary),
                    ),
                  ],
                ],
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 12),
              Icon(Icons.check_rounded, color: context.link, size: 24),
              const SizedBox(width: 7),
            ],
          ],
        ),
      ),
    ),
  );
}
