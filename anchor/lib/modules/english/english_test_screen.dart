import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/responsive/desktop_scaffold.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/slice_widgets.dart';
import 'english_provider.dart';
import 'english_word_model.dart';

class EnglishTestScreen extends ConsumerStatefulWidget {
  final List<EnglishWord> words;

  const EnglishTestScreen({super.key, required this.words});

  @override
  ConsumerState<EnglishTestScreen> createState() => _EnglishTestScreenState();
}

class _EnglishTestScreenState extends ConsumerState<EnglishTestScreen> {
  int _currentIndex = 0;
  int _score = 0;
  bool _isFinished = false;
  String? _selectedOption;
  bool _locked = false;

  late List<_Question> _questions;

  @override
  void initState() {
    super.initState();
    _generateQuestions();
  }

  void _generateQuestions() {
    final random = Random();
    _questions = widget.words.map((word) {
      final otherMeanings = widget.words
          .where((w) => w.word != word.word)
          .map((w) => w.meaning)
          .toList();
      otherMeanings.shuffle(random);

      final distractors = otherMeanings.take(3).toList();
      final options = <String>[word.meaning, ...distractors];
      options.shuffle(random);

      return _Question(
        word: word.word,
        correctMeaning: word.meaning,
        options: options,
      );
    }).toList();
    _questions.shuffle(random);
  }

  Future<void> _answerQuestion(String selectedOption) async {
    if (_locked) return;
    final isCorrect = selectedOption == _questions[_currentIndex].correctMeaning;

    setState(() {
      _selectedOption = selectedOption;
      _locked = true;
      if (isCorrect) _score++;
    });

    await Future.delayed(const Duration(milliseconds: 650));
    if (!mounted) return;

    if (_currentIndex < _questions.length - 1) {
      setState(() {
        _currentIndex++;
        _selectedOption = null;
        _locked = false;
      });
    } else {
      setState(() {
        _isFinished = true;
        _selectedOption = null;
        _locked = false;
      });
      ref.read(englishProvider.notifier).submitTestScore(_score);
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _questions.length;
    final progress = total > 0
        ? (_isFinished ? 1.0 : (_currentIndex + 1) / total)
        : 0.0;

    return Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: DesktopMaxWidth(
          maxContentWidth: 680,
          horizontalPadding: 0,
          child: Column(
            children: [
              AnchorPageHeader(
                eyebrow: 'VOCABULARY QUIZ',
                title: 'Daily Test',
                onBack: () => Navigator.pop(context),
                actions: [
                  if (!_isFinished && total > 0)
                    StatusPill(
                      label: '${_currentIndex + 1} / $total',
                      color: AnchorTheme.accent,
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: AnchorProgressBar(progress: progress, height: 5),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: _questions.isEmpty
                    ? Center(
                        child: Text(
                          'No vocabulary words loaded yet.',
                          style: GoogleFonts.inter(color: AnchorTheme.textMuted),
                        ),
                      )
                    : (_isFinished ? _buildResults() : _buildQuestion()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuestion() {
    final question = _questions[_currentIndex];
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 24),
          Text(
            'SELECT THE MATCHING DEFINITION',
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.5,
              color: AnchorTheme.textMuted,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          Text(
            question.word,
            style: AnchorTheme.display(36),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 32),
          ...question.options.map((option) {
            final isSelected = _selectedOption == option;
            final isCorrect = option == question.correctMeaning;
            Color? borderColor;
            Color? bgColor;

            if (_locked) {
              if (isCorrect) {
                borderColor = AnchorTheme.statusGreen;
                bgColor = AnchorTheme.statusGreen.withValues(alpha: 0.14);
              } else if (isSelected) {
                borderColor = AnchorTheme.statusRed;
                bgColor = AnchorTheme.statusRed.withValues(alpha: 0.14);
              }
            }

            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: CleanCard(
                onTap: _locked ? null : () => _answerQuestion(option),
                color: bgColor,
                borderColor: borderColor,
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        option,
                        style: GoogleFonts.inter(
                          fontSize: 14.5,
                          color: AnchorTheme.textPrimary,
                          height: 1.4,
                        ),
                      ),
                    ),
                    if (_locked && (isCorrect || isSelected)) ...[
                      const SizedBox(width: 12),
                      Icon(
                        isCorrect
                            ? Icons.check_circle_rounded
                            : Icons.cancel_rounded,
                        size: 20,
                        color: isCorrect
                            ? AnchorTheme.statusGreen
                            : AnchorTheme.statusRed,
                      ),
                    ],
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildResults() {
    final total = _questions.length;
    final passed = _score >= (total * 0.7).round();

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: CleanCard(
          padding: const EdgeInsets.all(32),
          showGlow: passed,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: (passed ? AnchorTheme.accent : AnchorTheme.statusOrange)
                      .withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  passed ? Icons.emoji_events_rounded : Icons.fitness_center_rounded,
                  size: 30,
                  color: passed ? AnchorTheme.accent : AnchorTheme.statusOrange,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                passed ? 'Sharp Vocabulary' : 'Keep Building',
                style: AnchorTheme.display(24),
              ),
              const SizedBox(height: 8),
              Text(
                'YOUR SCORE',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.4,
                  color: AnchorTheme.textMuted,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '$_score / $total',
                style: AnchorTheme.display(48, color: AnchorTheme.accent),
              ),
              const SizedBox(height: 28),
              SizedBox(
                width: 200,
                height: 46,
                child: PrimaryButton('Done', () => Navigator.pop(context)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Question {
  final String word;
  final String correctMeaning;
  final List<String> options;

  _Question({
    required this.word,
    required this.correctMeaning,
    required this.options,
  });
}
