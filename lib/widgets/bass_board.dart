import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/notation.dart';
import '../theme.dart';

/// Durante l'editing di una miniatura, i pulsanti scrivono nella bozza
/// anziché passare alla normale modalità di inserimento dei bassi.
class BassDraftInput extends InheritedWidget {
  const BassDraftInput({super.key, required this.onButton, required this.highlighted,
    required this.flat, required super.child});

  final ValueChanged<int>? onButton;
  final Set<int> highlighted;
  final bool flat;

  @override
  bool updateShouldNotify(BassDraftInput oldWidget) =>
      oldWidget.onButton != onButton || oldWidget.flat != flat ||
      oldWidget.highlighted != highlighted;
}

/// Bottoniera bassi Stradella (72 bassi, stile FR-1X): 12 righe ordinate
/// per quinte × 6 colonne (contrabbasso, basso, Magg, min, 7ª, dim).
/// Le colonne sono sfalsate in diagonale come sullo strumento e i bassi
/// di riferimento (La♭, Do, Mi) portano la "fossetta".
/// Codice bottone = tipo*12 + nota (vedi Entry.basses).
class BassBoard extends StatefulWidget {
  final bool italian;
  final ValueChanged<int> onTap;
  final bool fitHeight;
  final Set<int> highlighted;
  final TextStyle? labelStyle;

  const BassBoard({super.key, required this.italian, required this.onTap,
    this.fitHeight = false, this.highlighted = const {}, this.labelStyle});

  @override
  State<BassBoard> createState() => _BassBoardState();
}

class _BassBoardState extends State<BassBoard> {
  static const double rowH = 52;
  static const double btn = 46;

  /// Sfalsamento verticale fra colonne adiacenti: crea le diagonali
  /// dei bassi come sulla bottoniera reale.
  static const double diag = 22;

  /// Indice della riga del Do.
  static const int _doRow = 6;

  final ScrollController _scroll = ScrollController();
  bool _didCenter = false;

  @override
  void didUpdateWidget(BassBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final code = widget.highlighted.firstOrNull;
    if (code == null || oldWidget.highlighted.contains(code)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final view = _scroll.position.viewportDimension;
      final scale = widget.fitHeight ? (view / (12 * rowH + 5 * diag)).clamp(.58, 1.0) : 1.0;
      final row = kStradellaFifths.indexOf(code % 12);
      final top = _topOf(row, code ~/ 12) * scale;
      if (top < _scroll.offset || top + btn * scale > _scroll.offset + view) {
        _scroll.jumpTo((top - view / 2 + btn * scale / 2)
            .clamp(0.0, _scroll.position.maxScrollExtent));
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Posizione verticale del bottone: la colonna più a destra (dim) è più
  /// in alto, quella del contrabbasso più in basso — diagonali che salgono
  /// verso destra, come sullo strumento.
  double _topOf(int rowIdx, int type) =>
      rowIdx * rowH + (rowH - btn) / 2 + (5 - type) * diag;

  @override
  Widget build(BuildContext context) {
    final input = context.dependOnInheritedWidgetOfExactType<BassDraftInput>();
    final draft = input?.onButton == null ? null : input;
    final style = widget.labelStyle ?? mono(weight: FontWeight.w700);
    final totalH = 12 * rowH + 5 * diag;
    return TextFieldTapRegion(enabled: draft != null, child: LayoutBuilder(
      builder: (context, constraints) {
        final scale = widget.fitHeight
            ? ((constraints.maxHeight - 26) / totalH).clamp(0.58, 1.0)
            : 1.0;
        final diameter = btn * scale;
        if (!_didCenter) {
          _didCenter = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!_scroll.hasClients) return;
            // Centra sulla riga del Do.
            final target = _topOf(_doRow, 1) * scale +
                diameter / 2 -
                (constraints.maxHeight - 26) / 2;
            _scroll
                .jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
          });
        }
        final colW = constraints.maxWidth / 6;
        return DecoratedBox(
          decoration: const BoxDecoration(
            color: Palette.bg,
            border: Border(top: BorderSide(color: Palette.line)),
          ),
          child: Column(
            children: [
              _header(style),
              Expanded(
                child: SingleChildScrollView(
                  controller: _scroll,
                  child: SizedBox(
                    height: totalH * scale,
                    width: constraints.maxWidth,
                    child: Stack(
                      children: [
                        for (var r = 0; r < kStradellaFifths.length; r++)
                          for (var type = 0; type < 6; type++)
                            Positioned(
                              left: type * colW + (colW - diameter) / 2,
                              top: _topOf(r, type) * scale,
                              child: _button(kStradellaFifths[r], type, diameter, draft, style),
                            ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ));
  }

  /// Intestazione colonne: 3ª  B  M  m  7  d
  Widget _header(TextStyle style) {
    return Container(
      height: 26,
      decoration: const BoxDecoration(
        color: Palette.panel,
        border: Border(bottom: BorderSide(color: Palette.line)),
      ),
      child: Row(
        children: [
          for (final l in kStradellaColumns)
            Expanded(
              child: Center(
                child: Text(l,
                    style: style.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Palette.muted)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _button(int pc, int type, double diameter, BassDraftInput? draft, TextStyle style) {
    final code = type * 12 + pc;
    final label = bassLabel(code, italian: widget.italian, flat: draft?.flat ?? false);
    final highlighted = (draft?.highlighted ?? widget.highlighted).contains(code);
    final isBassCol = type == 1;
    // "Fossette" di riferimento come sullo strumento: Do (principale),
    // Mi e Lab (secondarie) sulla colonna dei bassi.
    final isDoBass = isBassCol && pc == 0;
    final isRefBass = isBassCol && (pc == 4 || pc == 8);
    return Semantics(
      button: true,
      selected: highlighted,
      label: label,
      child: InkWell(
        key: ValueKey('stradella-$code'),
        canRequestFocus: draft == null,
        customBorder: const CircleBorder(),
        onTap: () {
          HapticFeedback.lightImpact();
          (draft?.onButton ?? widget.onTap)(code);
        },
        child: Container(
          width: diameter,
          height: diameter,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: highlighted
                  ? const [Palette.brass, Palette.brassDeep]
                  : isBassCol
                  ? const [Color(0xFF4A3D28), Palette.blackMid, Palette.blackBot]
                  : const [
                      Palette.blackTop,
                      Palette.blackMid,
                      Palette.blackBot
                    ],
            ),
            border: Border.all(
              color: isDoBass
                  ? Palette.brass
                  : (isRefBass
                      ? Palette.brassDim
                      : (isBassCol ? Palette.brassDim : Palette.line)),
              width: (isDoBass || isRefBass) ? 2.5 : 1.5,
            ),
            boxShadow: const [
              BoxShadow(
                  color: Colors.black54, blurRadius: 3, offset: Offset(1, 2)),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Text(
                    label,
                    style: style.copyWith(
                      fontSize: isBassCol ? 13 : 11,
                      fontWeight: isBassCol ? FontWeight.w800 : FontWeight.w700,
                      color: highlighted
                          ? Palette.bg : (isBassCol ? Palette.brass : Palette.ivory),
                    ),
                  ),
                ),
              ),
              // Fossetta: puntino sotto l'etichetta.
              if (isDoBass || isRefBass)
                Positioned(
                  bottom: 5,
                  child: Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isDoBass ? Palette.brass : Palette.brassDim,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
