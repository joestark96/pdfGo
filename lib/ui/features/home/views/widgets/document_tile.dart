import 'package:flutter/material.dart';

import '../../../../../domain/models/pdf_book_entry.dart';
import '../../../../core/app_theme.dart';
import '../../../../core/formatters.dart';

enum DocumentTileAction {
  open,
  share,
  rename,
  setTag,
  extractPages,
  organizePages,
  compress,
  watermark,
  convertToMusicXml,
  removeFromRecent,
  deleteFile,
}

class DocumentTile extends StatelessWidget {
  const DocumentTile({
    super.key,
    required this.entry,
    required this.onTap,
    required this.onToggleFavorite,
    required this.onAction,
  });

  final PdfBookEntry entry;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;
  final ValueChanged<DocumentTileAction> onAction;

  @override
  Widget build(BuildContext context) {
    final isEpub = entry.isEpub;
    final isMusicXml = entry.isMusicXml;
    final badgeColor = isEpub
        ? const Color(0xFF0F766E)
        : isMusicXml
        ? const Color(0xFF7C3AED)
        : AppTheme.brandRed;
    final hasProgress = entry.pageCount > 0;
    final subtitleText = [
      Formatters.fileSize(entry.sizeBytes),
      if (hasProgress)
        '${isEpub
            ? 'Cap.'
            : isMusicXml
            ? 'Comp.'
            : 'Pág.'} ${entry.lastPage}/${entry.pageCount}',
      Formatters.shortDate(entry.lastOpenedAt),
    ].join(' • ');

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 52,
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      isEpub
                          ? Icons.menu_book_rounded
                          : isMusicXml
                          ? Icons.music_note_rounded
                          : Icons.picture_as_pdf_rounded,
                      color: badgeColor,
                      size: 22,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isEpub
                          ? 'EPUB'
                          : isMusicXml
                          ? 'MXL'
                          : 'PDF',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: badgeColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            entry.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (entry.tag.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Theme.of(
                                context,
                              ).colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              entry.tag,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitleText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (hasProgress && entry.pageCount > 1) ...[
                      const SizedBox(height: 7),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: entry.readingProgress,
                          minHeight: 4,
                          backgroundColor: Theme.of(
                            context,
                          ).colorScheme.surfaceContainerHighest,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: entry.isFavorite
                    ? 'Quitar de favoritos'
                    : 'Añadir a favoritos',
                onPressed: onToggleFavorite,
                icon: Icon(
                  entry.isFavorite
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  color: entry.isFavorite ? Colors.amber.shade600 : null,
                ),
              ),
              PopupMenuButton<DocumentTileAction>(
                tooltip: 'Más opciones',
                onSelected: onAction,
                itemBuilder: (context) => [
                  const PopupMenuItem(
                    value: DocumentTileAction.open,
                    child: ListTile(
                      leading: Icon(Icons.open_in_new_rounded),
                      title: Text('Abrir'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuItem(
                    value: DocumentTileAction.share,
                    child: ListTile(
                      leading: const Icon(Icons.share_outlined),
                      title: Text(
                        isEpub
                            ? 'Compartir EPUB'
                            : isMusicXml
                            ? 'Compartir Partitura'
                            : 'Compartir PDF',
                      ),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  const PopupMenuItem(
                    value: DocumentTileAction.rename,
                    child: ListTile(
                      leading: Icon(Icons.drive_file_rename_outline_rounded),
                      title: Text('Cambiar nombre visible'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  const PopupMenuItem(
                    value: DocumentTileAction.setTag,
                    child: ListTile(
                      leading: Icon(Icons.label_outline_rounded),
                      title: Text('Etiqueta / Carpeta'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  if (!isEpub && !isMusicXml) ...[
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: DocumentTileAction.extractPages,
                      child: ListTile(
                        leading: Icon(Icons.call_split_rounded),
                        title: Text('Dividir / Extraer páginas'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    const PopupMenuItem(
                      value: DocumentTileAction.organizePages,
                      child: ListTile(
                        leading: Icon(Icons.grid_view_rounded),
                        title: Text('Organizar y rotar páginas'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    const PopupMenuItem(
                      value: DocumentTileAction.compress,
                      child: ListTile(
                        leading: Icon(Icons.compress_rounded),
                        title: Text('Comprimir PDF'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    const PopupMenuItem(
                      value: DocumentTileAction.watermark,
                      child: ListTile(
                        leading: Icon(Icons.branding_watermark_outlined),
                        title: Text('Agregar marca de agua'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    const PopupMenuItem(
                      value: DocumentTileAction.convertToMusicXml,
                      child: ListTile(
                        leading: Icon(Icons.queue_music_rounded),
                        title: Text('Convertir a MusicXML (Beta)'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ],
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: DocumentTileAction.removeFromRecent,
                    child: ListTile(
                      leading: Icon(Icons.playlist_remove_rounded),
                      title: Text('Quitar de recientes'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  const PopupMenuItem(
                    value: DocumentTileAction.deleteFile,
                    child: ListTile(
                      leading: Icon(
                        Icons.delete_outline_rounded,
                        color: Colors.red,
                      ),
                      title: Text(
                        'Eliminar del dispositivo',
                        style: TextStyle(color: Colors.red),
                      ),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
