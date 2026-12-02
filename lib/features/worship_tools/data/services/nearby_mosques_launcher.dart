import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens a mosque search centred on the supplied current device location.
abstract final class NearbyMosquesLauncher {
  static const _channel = MethodChannel('quran/external_maps');
  static const _query = 'mosques';

  static Future<bool> open({
    required double latitude,
    required double longitude,
  }) async {
    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      return false;
    }
    final coordinates =
        '${latitude.toStringAsFixed(6)},${longitude.toStringAsFixed(6)}';
    if (!kIsWeb) {
      if (defaultTargetPlatform == TargetPlatform.android) {
        try {
          if (await _channel.invokeMethod<bool>('openGoogleMapsMosques', {
                'latitude': latitude,
                'longitude': longitude,
              }) ==
              true) {
            return true;
          }
        } catch (_) {
          // Missing or unavailable native handlers continue to the web fallback.
        }
      } else if (defaultTargetPlatform == TargetPlatform.iOS) {
        final googleMaps = Uri(
          scheme: 'comgooglemaps',
          host: '',
          queryParameters: {'q': _query, 'center': coordinates, 'zoom': '14'},
        );
        try {
          if (await canLaunchUrl(googleMaps) &&
              await _launch(googleMaps, LaunchMode.externalApplication)) {
            return true;
          }
        } catch (_) {
          // Google Maps may not be installed or may reject its URL scheme.
        }
        if (await _openAppleMaps(coordinates)) return true;
      }
    }

    return _launch(
      Uri.https('www.google.com', '/maps/search/', {
        'api': '1',
        'query': '$_query near $coordinates',
      }),
      LaunchMode.externalApplication,
    );
  }

  static Future<bool> _openAppleMaps(String coordinates) async {
    // Universal-link-only mode requires an installed app to handle these URLs;
    // a browser must not prematurely satisfy the Apple Maps fallback step.
    if (await _launch(
      Uri.https('maps.apple.com', '/search', {
        'query': _query,
        'center': coordinates,
      }),
      LaunchMode.externalNonBrowserApplication,
    )) {
      return true;
    }
    return _launch(
      Uri.https('maps.apple.com', '/', {
        'q': _query,
        'll': coordinates,
        'sll': coordinates,
      }),
      LaunchMode.externalNonBrowserApplication,
    );
  }

  static Future<bool> _launch(Uri uri, LaunchMode mode) async {
    try {
      return await launchUrl(uri, mode: mode);
    } catch (_) {
      return false;
    }
  }
}
