import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/pantheon_api.dart';
import '../theme.dart';
import '../widgets/states.dart';

/// Channels: Telegram, Discord and other gateways the daemon reports
/// on, with their health in plain words. Configuration lives on the
/// host; this screen only states what the daemon knows.
class ChannelsScreen extends StatefulWidget {
  final PantheonApi api;

  const ChannelsScreen({super.key, required this.api});

  @override
  State<ChannelsScreen> createState() => _ChannelsScreenState();
}

class _ChannelsScreenState extends State<ChannelsScreen> {
  Future<List<ChannelHealth>>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    setState(() {
      _future = widget.api.channelHealth();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Channels')),
      body: FutureBuilder<List<ChannelHealth>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
            );
          }
          if (snap.hasError) {
            return EmptyState(
              icon: Icons.cloud_off_outlined,
              isError: true,
              title: 'Channels cannot load',
              body: 'The server did not answer the channel health check.',
              ctaLabel: 'Retry',
              onCta: _load,
            );
          }
          final channels = snap.data ?? const <ChannelHealth>[];
          if (channels.isEmpty) {
            return const EmptyState(
              icon: Icons.send_outlined,
              title: 'No channels connected',
              body: 'Connect Telegram, Discord or another channel on the '
                  'machine running Pantheon, then check back here.',
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(
                P.pagePadding, 8, P.pagePadding, P.tabBarClearance),
            children: [
              for (final c in channels)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _channelCard(c),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _channelCard(ChannelHealth c) {
    final healthy = c.state == 'connected' && !c.stale;
    final color = healthy ? P.ok : (c.state == 'degraded' ? P.warn : P.err);
    return Container(
      padding: const EdgeInsets.all(P.cardPadding),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(P.cardRadius),
        border: Border.all(color: P.border),
      ),
      child: Row(
        children: [
          Container(
            width: P.tileSize,
            height: P.tileSize,
            decoration: BoxDecoration(
              color: P.accentSoft,
              borderRadius: BorderRadius.circular(P.tileRadius),
            ),
            child: Icon(Icons.send_rounded, color: P.accent, size: 21),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c.name, style: PT.rowTitle),
                const SizedBox(height: 2),
                Text(
                  c.lastError?.trim().isNotEmpty == true
                      ? c.lastError!
                      : healthy
                          ? 'Connected and answering'
                          : 'Not reporting a healthy state',
                  style: PT.meta,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              c.label,
              style:
                  PT.faint.copyWith(color: color, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
