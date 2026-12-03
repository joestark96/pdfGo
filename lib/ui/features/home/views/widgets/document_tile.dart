import 'package:flutter/material.dart';

import '../../../../../domain/models/pdf_book_entry.dart';
import '../../../../core/app_theme.dart';
import '../../../../core/formatters.dart';

enum DocumentTileAction {
  open,
  share,
  rename,
  extractPages,
  organizePages,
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
    final hasProgress = entry.pageCount > 0;
    final subtitleText = [
      Formatters.fileSize(entry.sizeBytes),
      if (hasProgress) 'Pág. ${entry.lastPage}/${entry.pageCount}',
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
                  color: AppTheme.brandRed.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.picture_as_pdf_rounded,
                      color: AppTheme.brandRed,
                      size: 22,
                    ),
                    SizedBox(height: 2),
                    Text(
                      'PDF',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.brandRed,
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
                    Text(
                      entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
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
                itemBuilder: (context) => const [
                  PopupMenuItem(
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
                      leading: Icon(Icons.share_outlined),
                      title: Text('Compartir PDF'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuItem(
                    value: DocumentTileAction.rename,
                    child: ListTile(
                      leading: Icon(Icons.drive_file_rename_outline_rounded),
                      title: Text('Cambiar nombre visible'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuDivider(),
                  PopupMenuItem(
                    value: DocumentTileAction.extractPages,
                    child: ListTile(
                      leading: Icon(Icons.call_split_rounded),
                      title: Text('Dividir / Extraer páginas'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuItem(
                    value: DocumentTileAction.organizePages,
                    child: ListTile(
                      leading: Icon(Icons.grid_view_rounded),
                      title: Text('Organizar y rotar páginas'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuDivider(),
                  PopupMenuItem(
                    value: DocumentTileAction.removeFromRecent,
                    child: ListTile(
                      leading: Icon(Icons.playlist_remove_rounded),
                      title: Text('Quitar de recientes'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuItem(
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
