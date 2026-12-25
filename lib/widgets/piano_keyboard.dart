import 'dart:async';

import 'package:flutter/material.dart';

import '../models/notation.dart';
import '../theme.dart';

/// Tastiera verticale in vista fisarmonica: nota più grave in cima,
/// più acuta in fondo. Si3 (B3, 59) in cima .. Do6 (C6, 84) in fondo.
class PianoKeyboard extends StatefulWidget {
  final bool adjustableHeight;
  final bool italian;
  final ValueChanged<int> onTap;

  /// Note evidenziate (voce selezionata o in riproduzione).
  final Set<int> highlightedMidis;
  final Map<int, List<int>> runPositions;
  final Map<int, bool> heldFingers;

  /// Nota a fuoco, marcata più forte delle altre evidenziate.
  final int? focusMidi;

  /// Diteggiatura da mostrare sui tasti evidenziati.
  final Map<int, int> fingers;

  /// Sostituzioni di dito (es. 3-1) sui tasti evidenziati.
  final Map<int, int> fingers2;

  const PianoKeyboard({
    super.key,
    required this.italian,
    required this.onTap,
    this.adjustableHeight = false,
    this.highlightedMidis = const {},
    this.runPositions = const {},
    this.heldFingers = const {},
    this.focusMidi,
    this.fingers = const {},
    this.fingers2 = const {},
  });

  @override
  State<PianoKeyboard> createState() => _PianoKeyboardState();
}

class _PianoKeyboardState extends State<PianoKeyboard> {
  int _zoomStep = 1;
  double get _scale => widget.adjustableHeight ? 1 + _zoomStep * .25 : 1;
  double get whiteH => 44 * _scale;
  double get blackH => 30 * _scale;
  static const double blackWidthFactor = 0.56;

  final ScrollController _scroll = ScrollController();
  final Set<int> _flash = {};
  bool _didCenter = false;

  late final List<int> _whiteMidis; // ascendente
  late final List<int> _blackMidis;

  @override
  void initState() {
    super.initState();
    _whiteMidis = [
      for (var m = kLowMidi; m <= kHighMidi; m++)
        if (!isBlackKey(m)) m
    ];
    _blackMidis = [
      for (var m = kLowMidi; m <= kHighMidi; m++)
        if (isBlackKey(m)) m
    ];
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Indice di display (0 = più grave, in cima — vista fisarmonica).
  int _whiteDisplayIndex(int midi) => _whiteMidis.indexOf(midi);

  double get _totalHeight => _whiteMidis.length * whiteH;

  @override
  void didUpdateWidget(PianoKeyboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final midi = widget.focusMidi ?? widget.highlightedMidis.firstOrNull;
    if (midi == null || (oldWidget.focusMidi == widget.focusMidi &&
        oldWidget.highlightedMidis.contains(midi))) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final row = _whiteMidis.indexWhere((key) => key >= midi);
      if (row < 0) return;
      final top = (row - (isBlackKey(midi) ? 0.5 : 0)) * whiteH;
      final view = _scroll.position.viewportDimension;
      if (top < _scroll.offset || top + whiteH > _scroll.offset + view) {
        _scroll.jumpTo((top - view / 2 + whiteH / 2)
            .clamp(0.0, _scroll.position.maxScrollExtent));
      }
    });
  }

  void _handleTap(int midi) {
    widget.onTap(midi);
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    if (!reduceMotion) {
      setState(() => _flash.add(midi));
      Timer(const Duration(milliseconds: 130), () {
        if (mounted) setState(() => _flash.remove(midi));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.adjustableHeight) return _keyboard();
    return Column(children: [
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(
          tooltip: 'Riduci altezza dei tasti',
          onPressed: _zoomStep > 0 ? () => _zoom(-1) : null,
          icon: const Icon(Icons.remove),
        ),
        Text('${(_scale * 100).round()}%'),
        IconButton(
          tooltip: 'Aumenta altezza dei tasti',
          onPressed: _zoomStep < 6 ? () => _zoom(1) : null,
          icon: const Icon(Icons.add),
        ),
      ]),
      Expanded(child: _keyboard()),
    ]);
  }

  void _zoom(int delta) {
    final previous = whiteH;
    final center = _scroll.hasClients
        ? (_scroll.offset + _scroll.position.viewportDimension / 2) / previous
        : null;
    setState(() => _zoomStep += delta);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || center == null || !_scroll.hasClients) return;
      final position = _scroll.position;
      _scroll.jumpTo((center * whiteH - position.viewportDimension / 2)
          .clamp(0.0, position.maxScrollExtent));
    });
  }

  Widget _keyboard() {
    return LayoutBuilder(
      builder: (context, constraints) {
        // All'avvio, centra la tastiera.
        if (!_didCenter) {
          _didCenter = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!_scroll.hasClients) return;
            final target = (_totalHeight - constraints.maxHeight) / 2;
            _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
          });
        }

        final width = constraints.maxWidth;
        return DecoratedBox(
          decoration: const BoxDecoration(
            color: Palette.bg,
            border: Border(top: BorderSide(color: Palette.line)),
          ),
          child: SingleChildScrollView(
            controller: _scroll,
            child: SizedBox(
              height: _totalHeight,
              width: width,
              child: Stack(
                children: [
                  ..._whiteMidis.map(_buildWhiteKey),
                  ..._blackMidis.map((m) => _buildBlackKey(m, width)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildWhiteKey(int midi) {
    final i = _whiteDisplayIndex(midi);
    final pressed = _flash.contains(midi);
    final highlighted = widget.highlightedMidis.contains(midi);
    final focused = highlighted && widget.focusMidi == midi;
    final active = pressed || highlighted;
    final finger = highlighted ? widget.fingers[midi] : null;
    final finger2 = highlighted ? widget.fingers2[midi] : null;
    return Positioned(
      top: i * whiteH,
      left: 0,
      right: 0,
      height: whiteH,
      child: _KeyTouch(
        onTap: () => _handleTap(midi),
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: focused
                  // Nota a fuoco: tinta oro più chiara e luminosa.
                  ? const [Color(0xFFF2DFAE), Color(0xFFE3C077), Palette.brass]
                  : active
                      ? const [
                          Palette.brass,
                          Color(0xFFD9BD7C),
                          Palette.brassDim
                        ]
                      : const [
                          Palette.whiteTop,
                          Palette.whiteMid,
                          Palette.whiteBot
                        ],
            ),
            border: Border(
              left: BorderSide(
                  color: highlighted ? Palette.ivory : Palette.brass,
                  width: focused ? 9 : (highlighted ? 5 : 3)),
              bottom: const BorderSide(color: Palette.line, width: 1),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: widget.runPositions.containsKey(midi)
              ? _runLabel(midi, small: false)
              : Row(
            children: [
              _fingerOnKey(finger, finger2, small: false, held: widget.heldFingers[midi]),
              if (!widget.adjustableHeight) const Spacer(),
              _keyLabel(
                midi,
                color: active ? Palette.brassDeep : const Color(0xFF6B5E4C),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBlackKey(int midi, double keyboardWidth) {
    // Centrato sul confine tra i due tasti bianchi corretti. In vista
    // fisarmonica il bianco più grave (midi-1) sta più in alto: il confine con
    // quello più acuto (midi+1) è il suo bordo INFERIORE.
    final lowerWhiteIndex = _whiteDisplayIndex(midi - 1);
    final boundaryY = (lowerWhiteIndex + 1) * whiteH;
    final pressed = _flash.contains(midi);
    final highlighted = widget.highlightedMidis.contains(midi);
    final focused = highlighted && widget.focusMidi == midi;
    final active = pressed || highlighted;
    final finger = highlighted ? widget.fingers[midi] : null;
    final finger2 = highlighted ? widget.fingers2[midi] : null;
    return Positioned(
      top: boundaryY - blackH / 2,
      right: 0,
      height: blackH,
      width: keyboardWidth * blackWidthFactor,
      child: SizedBox.expand(
        child: _KeyTouch(
          onTap: () => _handleTap(midi),
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: focused
                    // Nota a fuoco: oro più chiaro.
                    ? const [Color(0xFFE3C077), Palette.brass, Palette.brassDim]
                    : active
                        ? const [
                            Palette.brass,
                            Palette.brassDim,
                            Palette.brassDeep
                          ]
                        : const [
                            Palette.blackTop,
                            Palette.blackMid,
                            Palette.blackBot
                          ],
              ),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(4),
                bottomLeft: Radius.circular(4),
              ),
              border: highlighted
                  ? Border(
                      left: BorderSide(
                          color: Palette.ivory, width: focused ? 4 : 2),
                      top: BorderSide(
                          color: Palette.ivory, width: focused ? 4 : 2),
                      bottom: BorderSide(
                          color: Palette.ivory, width: focused ? 4 : 2),
                    )
                  : null,
              boxShadow: const [
                BoxShadow(color: Colors.black54, blurRadius: 4, offset: Offset(-1, 1)),
              ],
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: widget.runPositions.containsKey(midi)
                ? _runLabel(midi, small: true)
                : Row(
              children: [
                _fingerOnKey(finger, finger2, small: true, held: widget.heldFingers[midi]),
                Expanded(child: FittedBox(alignment: Alignment.centerRight,
                  fit: BoxFit.scaleDown, child: _keyLabel(
                  midi,
                  color: active ? Palette.bg : Palette.brass,
                  small: true,
                ))),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _runLabel(int midi, {required bool small}) {
    final positions = widget.runPositions[midi]!;
    final labels = [
      for (final position in positions.take(3)) position.toString(),
      if (positions.length > 3) '+${positions.length - 3}',
    ];
    return Tooltip(
      message: 'Ordine nella sequenza: ${positions.join(', ')}',
      child: LayoutBuilder(builder: (context, constraints) {
        return Stack(alignment: Alignment.centerLeft, children: [
          SizedBox(width: constraints.maxWidth * (small ? .50 : .42),
            child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
              child: Row(children: [
                _fingerOnKey(widget.fingers[midi], widget.fingers2[midi], small: small),
                _keyLabel(midi, color: small ? Palette.bg : Palette.brassDeep, small: small),
              ]),
            ),
          ),
          Align(alignment: Alignment.centerRight, child: SizedBox(
            width: constraints.maxWidth * (small ? .48 : .55),
            height: small ? blackH : whiteH - blackH,
            child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight,
              child: Row(children: [
                for (final label in labels)
                  Padding(padding: const EdgeInsets.only(left: 2),
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 19),
                      height: 19,
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: const Color(0xFFAD2633),
                        borderRadius: BorderRadius.circular(12)),
                      child: Text(label, style: const TextStyle(color: Colors.white,
                        fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                  ),
              ]),
            ),
          )),
        ]);
      }),
    );
  }

  /// Pallino col dito (o sostituzione 3-1), mostrato sul tasto evidenziato.
  Widget _fingerOnKey(int? finger, int? finger2, {required bool small, bool? held}) {
    if (finger == null) return const SizedBox.shrink();
    final d = small ? 17.0 : 22.0;
    final label = finger2 == null ? '$finger' : '$finger-$finger2';
    return Container(
      constraints: BoxConstraints(minWidth: d),
      height: d,
      padding: EdgeInsets.symmetric(horizontal: small ? 3 : 4),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: switch (held) {
          true => Palette.heldFinger,
          false => Palette.movingFinger,
          null => Palette.brassDeep,
        },
        borderRadius: BorderRadius.circular(d / 2),
        border: Border.all(color: Palette.ivory, width: 1.5),
      ),
      child: Text(label,
          style: mono(
              size: small ? 10 : 12,
              weight: FontWeight.w800,
              color: Palette.ivory)),
    );
  }

  Widget _keyLabel(int midi, {required Color color, bool small = false}) {
    final name = noteName(midi, italian: widget.italian);
    final oct = octaveOf(midi).toString();
    return RichText(
      text: TextSpan(
        style: mono(
          size: (small ? 11 : 13) * _scale,
          weight: FontWeight.w700,
          color: color,
        ),
        children: [
          TextSpan(text: name),
          // Ottava piccola, come pedice.
          TextSpan(
            text: oct,
            style: mono(
              size: (small ? 8 : 9) * _scale,
              weight: FontWeight.w400,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _KeyTouch extends StatelessWidget {
  final VoidCallback onTap;
  final Widget child;
  const _KeyTouch({required this.onTap, required this.child});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: child,
      ),
    );
  }
}
