import 'package:flutter/material.dart';
import 'package:pdfx/pdfx.dart';

import '../../../../core/pdf_page_thumbnail.dart';

class ThumbnailsGridSheet extends StatelessWidget {
  const ThumbnailsGridSheet({
    super.key,
    required this.document,
    required this.currentPage,
    required this.onSelectPage,
  });

  final PdfDocument document;
  final int currentPage;
  final ValueChanged<int> onSelectPage;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.72,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  const Icon(Icons.grid_view_rounded),
                  const SizedBox(width: 10),
                  Text(
                    'Páginas (${document.pagesCount})',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.all(16),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 150,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.72,
                ),
                itemCount: document.pagesCount,
                itemBuilder: (context, index) {
                  final pageNum = index + 1;
                  final isCurrent = pageNum == currentPage;
                  return GestureDetector(
                    onTap: () {
                      Navigator.of(context).pop();
                      onSelectPage(pageNum);
                    },
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Theme.of(context).cardColor,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isCurrent
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).dividerColor,
                          width: isCurrent ? 2.5 : 1,
                        ),
                      ),
                      child: Column(
                        children: [
                          Expanded(
                            child: PdfPageThumbnail(
                              document: document,
                              pageNumber: pageNum,
                              targetWidth: 240,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '$pageNum',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: isCurrent
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                              color: isCurrent
                                  ? Theme.of(context).colorScheme.primary
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ),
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
