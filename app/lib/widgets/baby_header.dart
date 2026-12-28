import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../data/feeding_store.dart';
import '../models/trends.dart';
import '../theme.dart';
import 'common.dart';

/// [BabyHeader] for the store's baby, as a sliver.
class BabySliverHeader extends StatelessWidget {
  const BabySliverHeader({super.key, required this.store, required this.onTap});

  final FeedingStore store;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final birth = store.birthDate;
    return SliverPersistentHeader(
      pinned: true,
      delegate: BabyHeader(
        name: store.babyName,
        age: birth == null ? '' : ageLabel(birth, store.now()),
        photo: store.babyPhoto,
        textScaler: MediaQuery.textScalerOf(context),
        onTap: onTap,
      ),
    );
  }
}

/// The baby's photo and name at the top of Today, Trends and Calendar. They shrink into a bar that
/// stays put as the page scrolls under it.
class BabyHeader extends SliverPersistentHeaderDelegate {
  const BabyHeader({required this.name, required this.age, required this.photo, required this.textScaler, required this.onTap});

  final String name;
  final String age;
  final Uint8List? photo;
  final TextScaler textScaler;
  final VoidCallback onTap;

  // Sizes are scaled here once, so the heights below match what is drawn.
  double get _bigName => textScaler.scale(30);
  double get _smallName => textScaler.scale(20);
  double get _ageSize => textScaler.scale(14);

  static const _nameLine = 1.25;
  static const _ageLine = 1.45;

  // Each drawn line rounds up to whole pixels, part way through the shrink too.
  static const _slack = 2.0;

  @override
  double get maxExtent => 16 + max(72, (_bigName * _nameLine + _ageSize * _ageLine).ceilToDouble() + _slack) + 8;

  @override
  double get minExtent => 8 + max(40, (_smallName * _nameLine).ceilToDouble() + _slack) + 8;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final textTheme = Theme.of(context).textTheme;
    final t = (shrinkOffset / (maxExtent - minExtent)).clamp(0.0, 1.0);
    return Material(
      color: context.colors.panel,
      surfaceTintColor: Colors.transparent,
      elevation: t == 1 ? 2 : 0,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, lerpDouble(16, 8, t)!, 20, 8),
          child: Row(
            children: [
              BabyAvatar(photo: photo, size: lerpDouble(72, 40, t)!),
              SizedBox(width: lerpDouble(16, 12, t)),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: TextScaler.noScaling,
                      style: textTheme.headlineLarge?.copyWith(fontSize: lerpDouble(_bigName, _smallName, t), height: _nameLine),
                    ),
                    if (age.isNotEmpty && t < 1)
                      ClipRect(
                        child: Align(
                          alignment: Alignment.topLeft,
                          heightFactor: 1 - t,
                          child: Opacity(
                            opacity: (1 - 2 * t).clamp(0.0, 1.0),
                            child: Text(
                              age,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textScaler: TextScaler.noScaling,
                              style: textTheme.bodyMedium?.copyWith(fontSize: _ageSize, height: _ageLine),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(BabyHeader old) => true;
}
