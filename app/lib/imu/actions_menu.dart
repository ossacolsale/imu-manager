import 'package:flutter/material.dart';

class ActionEntry {
  const ActionEntry(this.id, this.label, this.icon, {this.destructive = false});
  final String id, label;
  final IconData icon;
  final bool destructive;
}

class ActionsMenu extends StatefulWidget {
  const ActionsMenu({
    super.key,
    required this.label,
    required this.icon,
    required this.groups,
    required this.onSelected,
    this.enabled = true,
  });

  final String label;
  final IconData icon;
  final List<List<ActionEntry>> groups;
  final ValueChanged<String> onSelected;
  final bool enabled;

  @override
  State<ActionsMenu> createState() => _ActionsMenuState();
}

class _ActionsMenuState extends State<ActionsMenu> {
  final focus = FocusNode();

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: MenuAnchor(
        childFocusNode: focus,
        menuChildren: [
          for (final (index, group) in widget.groups.indexed) ...[
            if (index > 0) const Divider(height: 9),
            for (final entry in group)
              MenuItemButton(
                leadingIcon: Icon(entry.icon),
                style: entry.destructive
                    ? MenuItemButton.styleFrom(foregroundColor: colors.error)
                    : null,
                onPressed: widget.enabled
                    ? () => widget.onSelected(entry.id)
                    : null,
                child: Text(entry.label),
              ),
          ],
        ],
        builder: (context, controller, child) => OutlinedButton(
          focusNode: focus,
          onPressed: widget.enabled
              ? () {
                  if (controller.isOpen) {
                    controller.close();
                  } else {
                    controller.open();
                  }
                }
              : null,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsetsDirectional.fromSTEB(10, 0, 7, 0),
            minimumSize: const Size(48, 44),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 19),
              const SizedBox(width: 6),
              Text(widget.label),
              const Icon(Icons.arrow_drop_down, size: 22),
            ],
          ),
        ),
      ),
    );
  }
}
