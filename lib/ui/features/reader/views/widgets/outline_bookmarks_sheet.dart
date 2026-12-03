import 'package:flutter/material.dart';

import '../../../../../domain/models/pdf_bookmark.dart';
import '../../../../core/formatters.dart';

class OutlineBookmarksSheet extends StatelessWidget {
  const OutlineBookmarksSheet({
    super.key,
    required this.bookmarks,
    required this.onSelectBookmarkPage,
    required this.onDeleteBookmark,
  });

  final List<PdfBookmark> bookmarks;
  final ValueChanged<int> onSelectBookmarkPage;
  final ValueChanged<String> onDeleteBookmark;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.56,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  Icon(Icons.bookmarks_outlined),
                  SizedBox(width: 10),
                  Text(
                    'Mis Marcadores',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: bookmarks.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Aún no has guardado marcadores en este PDF.\nToca el ícono de marcador arriba para guardar la página actual.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: bookmarks.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final bm = bookmarks[index];
                        return ListTile(
                          leading: CircleAvatar(
                            radius: 16,
                            child: Text(
                              '${bm.pageNumber}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          title: Text(bm.label),
                          subtitle: Text(Formatters.shortDate(bm.createdAt)),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: () => onDeleteBookmark(bm.id),
                          ),
                          onTap: () {
                            Navigator.of(context).pop();
                            onSelectBookmarkPage(bm.pageNumber);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
