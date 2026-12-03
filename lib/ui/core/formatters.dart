import 'package:intl/intl.dart';

class Formatters {
  static String fileSize(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(2)} MB';
    final gb = mb / 1024;
    return '${gb.toStringAsFixed(2)} GB';
  }

  static String shortDate(DateTime date, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final diff = ref.difference(date);

    if (diff.inMinutes < 1 && !diff.isNegative) {
      return 'Hace un momento';
    }
    if (date.year == ref.year &&
        date.month == ref.month &&
        date.day == ref.day) {
      return 'Hoy ${DateFormat('HH:mm').format(date)}';
    }

    final yesterday = ref.subtract(const Duration(days: 1));
    if (date.year == yesterday.year &&
        date.month == yesterday.month &&
        date.day == yesterday.day) {
      return 'Ayer ${DateFormat('HH:mm').format(date)}';
    }

    const months = [
      'ene',
      'feb',
      'mar',
      'abr',
      'may',
      'jun',
      'jul',
      'ago',
      'sep',
      'oct',
      'nov',
      'dic',
    ];
    final m = months[(date.month - 1).clamp(0, 11)];
    return '${date.day.toString().padLeft(2, '0')} $m ${date.year}';
  }
}
