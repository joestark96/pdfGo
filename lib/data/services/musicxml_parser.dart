import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

class MusicScore {
  const MusicScore({
    required this.title,
    required this.composer,
    required this.initialTempo,
    required this.parts,
  });

  final String title;
  final String composer;
  final int initialTempo;
  final List<MusicPart> parts;
}

class MusicPart {
  const MusicPart({
    required this.id,
    required this.name,
    required this.measures,
  });

  final String id;
  final String name;
  final List<MusicMeasure> measures;
}

class MusicMeasure {
  const MusicMeasure({
    required this.number,
    required this.clefSign,
    required this.clefLine,
    required this.fifths,
    required this.beats,
    required this.beatType,
    required this.notes,
    required this.harmonies,
  });

  final int number;
  final String clefSign; // 'G', 'F', 'C'
  final int clefLine;
  final int fifths; // -7 .. +7
  final int beats;
  final int beatType;
  final List<MusicNote> notes;
  final List<MusicHarmony> harmonies;
}

class MusicNote {
  const MusicNote({
    required this.isRest,
    required this.isChord,
    required this.step,
    required this.alter,
    required this.octave,
    required this.noteType,
    required this.dots,
    required this.lyric,
  });

  final bool isRest;
  final bool isChord;
  final String step; // 'C'..'B'
  final int alter; // -1 flat, 0 natural, 1 sharp
  final int octave;
  final String noteType; // whole, half, quarter, eighth, 16th, 32nd
  final int dots;
  final String? lyric;
}

class MusicHarmony {
  const MusicHarmony({required this.label, required this.noteIndex});

  final String label;
  final int noteIndex;
}

class MusicXmlParser {
  const MusicXmlParser();

  Future<MusicScore> parseFile(String filePath) async {
    final file = File(filePath);
    if (!file.existsSync()) {
      throw const FileSystemException('Archivo de partitura no encontrado.');
    }

    final lower = filePath.toLowerCase();
    final String xmlContent;
    if (lower.endsWith('.mxl')) {
      final bytes = await file.readAsBytes();
      xmlContent = _extractMxlRootXml(bytes);
    } else {
      xmlContent = await file.readAsString();
    }

    return parseXmlString(
      xmlContent,
      fallbackTitle: p.basenameWithoutExtension(filePath),
    );
  }

  String _extractMxlRootXml(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    String? rootPath;

    final container = archive.files
        .where((f) => f.name == 'META-INF/container.xml')
        .firstOrNull;
    if (container != null) {
      final containerXml = utf8.decode(container.content as List<int>);
      final doc = XmlDocument.parse(containerXml);
      final rootfile = doc.findAllElements('rootfile').firstOrNull;
      rootPath = rootfile?.getAttribute('full-path');
    }

    ArchiveFile? target;
    if (rootPath != null) {
      target = archive.files.where((f) => f.name == rootPath).firstOrNull;
    }
    target ??= archive.files
        .where(
          (f) =>
              f.isFile &&
              !f.name.startsWith('META-INF/') &&
              (f.name.toLowerCase().endsWith('.musicxml') ||
                  f.name.toLowerCase().endsWith('.xml')),
        )
        .firstOrNull;

    if (target == null) {
      throw const FormatException(
        'No se encontró la partitura XML dentro del archivo .mxl.',
      );
    }
    return utf8.decode(target.content as List<int>);
  }

  MusicScore parseXmlString(
    String xmlContent, {
    String fallbackTitle = 'Partitura',
  }) {
    final doc = XmlDocument.parse(xmlContent);
    final root = doc.rootElement;

    final workTitle = root
        .findElements('work')
        .firstOrNull
        ?.findElements('work-title')
        .firstOrNull
        ?.innerText
        .trim();
    final movementTitle = root
        .findElements('movement-title')
        .firstOrNull
        ?.innerText
        .trim();
    final title = (workTitle != null && workTitle.isNotEmpty)
        ? workTitle
        : (movementTitle != null && movementTitle.isNotEmpty)
        ? movementTitle
        : fallbackTitle;

    var composer = '';
    final identification = root.findElements('identification').firstOrNull;
    if (identification != null) {
      for (final creator in identification.findElements('creator')) {
        if (creator.getAttribute('type') == 'composer') {
          composer = creator.innerText.trim();
          break;
        }
      }
    }

    var initialTempo = 90;
    final soundTempo = root
        .findAllElements('sound')
        .map((e) => e.getAttribute('tempo'))
        .whereType<String>()
        .firstOrNull;
    if (soundTempo != null) {
      final parsed = double.tryParse(soundTempo)?.round();
      if (parsed != null && parsed >= 30 && parsed <= 260) {
        initialTempo = parsed;
      }
    } else {
      final perMin = root
          .findAllElements('per-minute')
          .firstOrNull
          ?.innerText
          .trim();
      final parsed = perMin != null ? int.tryParse(perMin) : null;
      if (parsed != null && parsed >= 30 && parsed <= 260) {
        initialTempo = parsed;
      }
    }

    final partNames = <String, String>{};
    final partList = root.findElements('part-list').firstOrNull;
    if (partList != null) {
      for (final sp in partList.findElements('score-part')) {
        final id = sp.getAttribute('id') ?? '';
        final name =
            sp.findElements('part-name').firstOrNull?.innerText.trim() ??
            'Parte';
        if (id.isNotEmpty) {
          partNames[id] = name;
        }
      }
    }

    final parts = <MusicPart>[];
    for (final partEl in root.findElements('part')) {
      final id = partEl.getAttribute('id') ?? 'P1';
      final name = partNames[id] ?? 'Instrumento';
      final measures = <MusicMeasure>[];

      var clefSign = 'G';
      var clefLine = 2;
      var fifths = 0;
      var beats = 4;
      var beatType = 4;

      var measureCounter = 0;
      for (final mEl in partEl.findElements('measure')) {
        measureCounter++;
        final number =
            int.tryParse(mEl.getAttribute('number') ?? '') ?? measureCounter;

        final attrs = mEl.findElements('attributes').firstOrNull;
        if (attrs != null) {
          final keyEl = attrs.findElements('key').firstOrNull;
          final fStr = keyEl?.findElements('fifths').firstOrNull?.innerText;
          if (fStr != null) {
            fifths = int.tryParse(fStr.trim()) ?? fifths;
          }

          final timeEl = attrs.findElements('time').firstOrNull;
          if (timeEl != null) {
            beats =
                int.tryParse(
                  timeEl.findElements('beats').firstOrNull?.innerText.trim() ??
                      '',
                ) ??
                beats;
            beatType =
                int.tryParse(
                  timeEl
                          .findElements('beat-type')
                          .firstOrNull
                          ?.innerText
                          .trim() ??
                      '',
                ) ??
                beatType;
          }

          final clefEl = attrs.findElements('clef').firstOrNull;
          if (clefEl != null) {
            clefSign =
                clefEl.findElements('sign').firstOrNull?.innerText.trim() ??
                clefSign;
            clefLine =
                int.tryParse(
                  clefEl.findElements('line').firstOrNull?.innerText.trim() ??
                      '',
                ) ??
                clefLine;
          }
        }

        final notes = <MusicNote>[];
        final harmonies = <MusicHarmony>[];

        for (final child in mEl.childElements) {
          if (child.name.local == 'harmony') {
            final rootEl = child.findElements('root').firstOrNull;
            final rootStep =
                rootEl
                    ?.findElements('root-step')
                    .firstOrNull
                    ?.innerText
                    .trim() ??
                '';
            final rootAlter =
                int.tryParse(
                  rootEl
                          ?.findElements('root-alter')
                          .firstOrNull
                          ?.innerText
                          .trim() ??
                      '0',
                ) ??
                0;
            final kind =
                child.findElements('kind').firstOrNull?.getAttribute('text') ??
                _kindLabel(
                  child.findElements('kind').firstOrNull?.innerText.trim() ??
                      '',
                );
            if (rootStep.isNotEmpty) {
              final alterSym = rootAlter == 1
                  ? '#'
                  : rootAlter == -1
                  ? 'b'
                  : '';
              harmonies.add(
                MusicHarmony(
                  label: '$rootStep$alterSym$kind',
                  noteIndex: notes.length,
                ),
              );
            }
          } else if (child.name.local == 'note') {
            final isRest = child.findElements('rest').isNotEmpty;
            final isChord = child.findElements('chord').isNotEmpty;
            final pitchEl = child.findElements('pitch').firstOrNull;
            final step =
                pitchEl?.findElements('step').firstOrNull?.innerText.trim() ??
                'B';
            final alter =
                int.tryParse(
                  pitchEl
                          ?.findElements('alter')
                          .firstOrNull
                          ?.innerText
                          .trim() ??
                      '0',
                ) ??
                0;
            final octave =
                int.tryParse(
                  pitchEl
                          ?.findElements('octave')
                          .firstOrNull
                          ?.innerText
                          .trim() ??
                      '4',
                ) ??
                4;
            final noteType =
                child.findElements('type').firstOrNull?.innerText.trim() ??
                'quarter';
            final dots = child.findElements('dot').length;
            final lyric = child
                .findElements('lyric')
                .firstOrNull
                ?.findElements('text')
                .firstOrNull
                ?.innerText
                .trim();

            notes.add(
              MusicNote(
                isRest: isRest,
                isChord: isChord,
                step: step,
                alter: alter,
                octave: octave,
                noteType: noteType,
                dots: dots,
                lyric: lyric,
              ),
            );
          }
        }

        measures.add(
          MusicMeasure(
            number: number,
            clefSign: clefSign,
            clefLine: clefLine,
            fifths: fifths,
            beats: beats,
            beatType: beatType,
            notes: notes,
            harmonies: harmonies,
          ),
        );
      }

      parts.add(MusicPart(id: id, name: name, measures: measures));
    }

    return MusicScore(
      title: title,
      composer: composer,
      initialTempo: initialTempo,
      parts: parts,
    );
  }

  String _kindLabel(String kind) {
    return switch (kind) {
      'major' || '' => '',
      'minor' => 'm',
      'dominant' => '7',
      'major-seventh' => 'maj7',
      'minor-seventh' => 'm7',
      'diminished' => 'dim',
      'augmented' => 'aug',
      'suspended-fourth' => 'sus4',
      'suspended-second' => 'sus2',
      _ => kind,
    };
  }
}
