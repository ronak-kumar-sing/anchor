import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/responsive/desktop_scaffold.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/slice_widgets.dart';
import 'english_provider.dart';
import 'english_test_screen.dart';
import 'english_word_model.dart';

class EnglishWordsListScreen extends ConsumerWidget {
  final List<EnglishWord> words;

  const EnglishWordsListScreen({super.key, required this.words});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final englishState = ref.watch(englishProvider);

    return Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: DesktopMaxWidth(
          maxContentWidth: 820,
          horizontalPadding: 0,
          child: Column(
            children: [
              AnchorPageHeader(
                eyebrow: 'DAILY VOCABULARY',
                title: "Today's Words",
                onBack: () => Navigator.pop(context),
                actions: [
                  StatusPill(
                    label: '${words.length} WORDS',
                    color: AnchorTheme.accent,
                  ),
                ],
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.all(20),
                  itemCount: words.length,
                  itemBuilder: (context, index) {
                    final word = words[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: CleanCard(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text(
                                  word.word,
                                  style: AnchorTheme.display(21),
                                ),
                                const SizedBox(width: 8),
                                if (word.pronunciation.isNotEmpty)
                                  Expanded(
                                    child: Text(
                                      '/${word.pronunciation}/',
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        color: AnchorTheme.textMuted,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  )
                                else
                                  const Spacer(),
                                StatusPill(
                                  label: word.topic.toUpperCase(),
                                  color: AnchorTheme.textSecondary,
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              word.meaning,
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                color: AnchorTheme.textPrimary,
                                height: 1.45,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AnchorTheme.cardInset,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: AnchorTheme.cardBorder),
                              ),
                              child: Text(
                                '"${word.exampleSentence}"',
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontStyle: FontStyle.italic,
                                  color: AnchorTheme.textSecondary,
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(
                  20,
                  16,
                  20,
                  16 + MediaQuery.of(context).padding.bottom,
                ),
                decoration: const BoxDecoration(
                  color: AnchorTheme.backgroundDeep,
                  border: Border(top: BorderSide(color: AnchorTheme.cardBorder)),
                ),
                child: englishState.testTaken
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                "TODAY'S SCORE",
                                style: GoogleFonts.inter(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.2,
                                  color: AnchorTheme.textMuted,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${englishState.testScore} / ${words.length}',
                                style: AnchorTheme.display(20,
                                    color: AnchorTheme.accent),
                              ),
                            ],
                          ),
                          PrimaryButton(
                            'Retake Quiz',
                            () {
                              Navigator.of(context).push(MaterialPageRoute(
                                builder: (_) => EnglishTestScreen(words: words),
                              ));
                            },
                            isOutlined: true,
                          ),
                        ],
                      )
                    : SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: PrimaryButton(
                          "Take Today's Quiz",
                          () {
                            Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => EnglishTestScreen(words: words),
                            ));
                          },
                          icon: Icons.quiz_outlined,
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
