import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/di/service_locator.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/like_model.dart';
import '../../domain/entities/user.dart';
import '../providers/current_user_provider.dart';
import '../providers/discovery_provider.dart';
import '../providers/likes_provider.dart';
import '../providers/match_provider.dart';
import 'chat_screen.dart';
import 'details_screen.dart';
import 'match_screen.dart';
import 'package:cached_network_image/cached_network_image.dart';

class LikesScreen extends StatelessWidget {
  const LikesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Who Liked You',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        backgroundColor: colorScheme.surface,
        surfaceTintColor: Colors.transparent,
      ),
      body: Consumer<LikesProvider>(
        builder: (context, likesProvider, child) {
          if (likesProvider.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }

          final likes = likesProvider.likes;
          
          if (likes.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.favorite_border_rounded,
                    size: 64,
                    color: colorScheme.primary.withValues(alpha: 0.5),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'No likes yet',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Keep swiping to get noticed!',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.textTheme.bodyMedium?.color?.withValues(
                        alpha: 0.7,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          return GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              childAspectRatio: 0.75,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: likes.length,
            itemBuilder: (context, index) {
              final like = likes[index];
              return _LikeCard(like: like);
            },
          );
        },
      ),
    );
  }
}

class _LikeCard extends StatelessWidget {
  final LikeModel like;

  const _LikeCard({required this.like});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    
    return Stack(
      children: [
        // Background Image
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppThemeTokens.radiusLg),
            color: colorScheme.surfaceContainerHighest,
            image: like.likerImageUrl.isNotEmpty
                ? DecorationImage(
                    image: CachedNetworkImageProvider(like.likerImageUrl),
                    fit: BoxFit.cover,
                  )
                : null,
          ),
        ),
        
        // Gradient overlay
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppThemeTokens.radiusLg),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.black.withValues(alpha: 0.7),
              ],
              stops: const [0.5, 1.0],
            ),
          ),
        ),
        
        // Info
        Positioned(
          bottom: 12,
          left: 12,
          right: 12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${like.likerFirstName}, ${like.likerAge}',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              if (like.likerCity.isNotEmpty) ...[
                const SizedBox(height: 2),
                Row(
                  children: [
                    const Icon(
                      Icons.location_on,
                      color: Colors.white70,
                      size: 14,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        like.likerCity,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Colors.white70,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        
        // Match Badge
        if (like.isMutual)
          Positioned(
            top: 8,
            right: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: colorScheme.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.favorite,
                    size: 14,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Matched',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
          
        // Action Overlay (Tap to view or match back)
        Positioned.fill(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppThemeTokens.radiusLg),
              onTap: () => _handleLikeTap(context, like),
            ),
          ),
        ),
      ],
    );
  }

  Future<User> _resolveLikerUser(LikeModel like) async {
    try {
      final fetched = await ServiceLocator.userRepository.getUser(like.likerId);
      if (fetched != null) return fetched;
    } catch (_) {
      // Fall back to the denormalized fields stored in the like document.
    }
    return User(
      id: like.likerId,
      email: '',
      firstName: like.likerFirstName.isNotEmpty ? like.likerFirstName : 'Someone',
      lastName: '',
      age: like.likerAge,
      city: like.likerCity,
      country: '',
      imageUrl: like.likerImageUrl,
      gender: '',
      interests: const [],
    );
  }

  Future<void> _handleLikeTap(BuildContext context, LikeModel like) async {
    if (like.isMutual) {
      final user = await _resolveLikerUser(like);
      if (!context.mounted) return;
      context.read<MatchProvider>().addMatch(user);
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChangeNotifierProvider(
            create: (_) => ServiceLocator.createChatProvider(),
            child: ChatScreen(user: user),
          ),
        ),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 44,
                  backgroundColor: theme.colorScheme.surfaceContainerHighest,
                  backgroundImage: like.likerImageUrl.isNotEmpty
                      ? CachedNetworkImageProvider(like.likerImageUrl)
                      : null,
                  child: like.likerImageUrl.isEmpty
                      ? const Icon(Icons.person, size: 40)
                      : null,
                ),
                const SizedBox(height: 12),
                Text(
                  like.likerAge > 0
                      ? '${like.likerFirstName}, ${like.likerAge}'
                      : like.likerFirstName,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (like.likerCity.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    like.likerCity,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.textTheme.bodyMedium?.color?.withValues(
                        alpha: 0.7,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: () async {
                      Navigator.of(sheetContext).pop();
                      await _likeBackAndMatch(context, like);
                    },
                    icon: const Icon(Icons.favorite_rounded),
                    label: const Text('Like Back & Match'),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: OutlinedButton(
                    onPressed: () async {
                      Navigator.of(sheetContext).pop();
                      final user = await _resolveLikerUser(like);
                      if (!context.mounted) return;
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => DetailsScreen(user: user),
                        ),
                      );
                    },
                    child: const Text('View Profile'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _likeBackAndMatch(BuildContext context, LikeModel like) async {
    final currentUserProvider = context.read<CurrentUserProvider>();
    final matchProvider = context.read<MatchProvider>();
    final discoveryProvider = context.read<DiscoveryProvider>();
    final currentUser = currentUserProvider.currentUser;

    if (currentUser != null && !currentUser.favoriteUserIds.contains(like.likerId)) {
      final updatedFavorites = List<String>.from(currentUser.favoriteUserIds)
        ..add(like.likerId);
      currentUserProvider.updateLocalUser(
        currentUser.copyWith(favoriteUserIds: updatedFavorites),
      );
      try {
        await ServiceLocator.userRepository.updateUserField(currentUser.id, {
          'favoriteUserIds': updatedFavorites,
        });
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Failed to persist like back for ${like.likerId}: $e');
        }
      }
    }

    final matchedUser = await _resolveLikerUser(like);
    matchProvider.addMatch(matchedUser);
    discoveryProvider.markUserMatched(matchedUser.id);

    if (!context.mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => MatchScreen(user: matchedUser)),
    );
  }
}
