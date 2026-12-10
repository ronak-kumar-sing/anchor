import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/widgets/slice_widgets.dart';
import 'english_word_model.dart';

class WordOfTheDayCard extends StatelessWidget {
  final EnglishWord word;
  final int totalWordsCount;
  final VoidCallback onSeeAll;
  final VoidCallback onStartTest;
  final bool testTaken;
  final int testScore;

  const WordOfTheDayCard({
    super.key,
    required this.word,
    this.totalWordsCount = 10,
    required this.onSeeAll,
    required this.onStartTest,
    required this.testTaken,
    required this.testScore,
  });

  @override
  Widget build(BuildContext context) {
    return CleanCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: AnchorTheme.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.menu_book_rounded,
                  size: 15,
                  color: AnchorTheme.accent,
                ),
              ),
              const SizedBox(width: 10),
              const SectionHeader(label: 'Word of the Day'),
              const Spacer(),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: onSeeAll,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'See all $totalWordsCount',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AnchorTheme.accent,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.arrow_forward_rounded,
                        size: 14,
                        color: AnchorTheme.accent,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  word.word,
                  style: AnchorTheme.display(26),
                ),
              ),
              if (word.pronunciation.isNotEmpty) ...[
                const SizedBox(width: 10),
                Text(
                  '/${word.pronunciation}/',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: AnchorTheme.textMuted,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            word.meaning,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              color: AnchorTheme.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AnchorTheme.cardInset,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AnchorTheme.cardBorder),
            ),
            child: Text(
              '"${word.exampleSentence}"',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontStyle: FontStyle.italic,
                color: AnchorTheme.textSecondary,
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 16),
          testTaken
              ? Row(
                  children: [
                    Text(
                      "Today's quiz: ",
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AnchorTheme.textMuted,
                      ),
                    ),
                    Text(
                      '$testScore / $totalWordsCount',
                      style: AnchorTheme.display(
                        15,
                        color: testScore >= (totalWordsCount * 0.7).round()
                            ? AnchorTheme.statusGreen
                            : testScore >= (totalWordsCount * 0.5).round()
                                ? AnchorTheme.statusOrange
                                : AnchorTheme.statusRed,
                      ),
                    ),
                    const Spacer(),
                    PrimaryButton(
                      'Retake',
                      onStartTest,
                      isOutlined: true,
                      height: 36,
                    ),
                  ],
                )
              : SizedBox(
                  width: double.infinity,
                  child: PrimaryButton(
                    "Take Today's Quiz",
                    onStartTest,
                    isOutlined: true,
                    icon: Icons.quiz_outlined,
                    height: 40,
                  ),
                ),
        ],
      ),
    );
  }
}
