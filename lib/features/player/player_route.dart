/// Location of the full-screen player for [itemId], optionally starting at
/// [startPosition] (e.g. when handing off from DLNA casting back to local).
///
/// The item is a query parameter so `/player` stays a single route: a nested
/// `/player/:itemId` route would build an empty player page underneath the one
/// that carries the item.
String playerLocation(String itemId, {Duration? startPosition}) => Uri(
  path: '/player',
  queryParameters: {
    'item': itemId,
    if (startPosition != null && startPosition > Duration.zero)
      'pos': '${startPosition.inMilliseconds}',
  },
).toString();
