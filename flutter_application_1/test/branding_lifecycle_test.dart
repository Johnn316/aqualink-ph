import 'dart:async';

import 'package:flutter_application_1/core/services/branding_lifecycle.dart';
import 'package:flutter_test/flutter_test.dart';

class TestCodedError implements Exception {
  TestCodedError(this.code);

  final String code;
}

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  group('BrandingLifecycleController', () {
    test('signed-out state uses fallback without opening Firestore', () async {
      final auth = StreamController<String?>();
      var starts = 0;
      final controller = BrandingLifecycleController(
        authChanges: auth.stream,
        brandingSnapshots: () {
          starts++;
          return const Stream.empty();
        },
      )..start();

      auth.add(null);
      await settle();

      expect(starts, 0);
      expect(controller.state, BrandingLoadState.signedOut);
      expect(controller.stationName, 'Edelycalie');
      expect(controller.stationTagline, 'Water Refilling Station');

      controller.dispose();
      await auth.close();
    });

    test(
      'sign-in starts once and duplicate auth events do not resubscribe',
      () async {
        final auth = StreamController<String?>();
        final branding = StreamController<Map<String, dynamic>>();
        var starts = 0;
        final controller = BrandingLifecycleController(
          authChanges: auth.stream,
          brandingSnapshots: () {
            starts++;
            return branding.stream;
          },
        )..start();

        auth.add('user-a');
        await settle();
        auth.add('user-a');
        await settle();
        expect(starts, 1);
        expect(controller.state, BrandingLoadState.loading);

        branding.add({
          'stationName': 'Symposium Station',
          'stationTagline': 'Purified Water',
        });
        await settle();
        expect(controller.state, BrandingLoadState.ready);
        expect(controller.stationName, 'Symposium Station');

        controller.dispose();
        await auth.close();
        await branding.close();
      },
    );

    test('sign-out cancels branding and restores safe fallback', () async {
      final auth = StreamController<String?>();
      final streams = <StreamController<Map<String, dynamic>>>[];
      var cancellations = 0;
      final controller = BrandingLifecycleController(
        authChanges: auth.stream,
        brandingSnapshots: () {
          late final StreamController<Map<String, dynamic>> stream;
          stream = StreamController<Map<String, dynamic>>(
            onCancel: () => cancellations++,
          );
          streams.add(stream);
          return stream.stream;
        },
      )..start();

      auth.add('user-a');
      await settle();
      streams.single.add({'stationName': 'Loaded', 'stationTagline': 'Tag'});
      await settle();
      auth.add(null);
      await settle();

      expect(cancellations, 1);
      expect(controller.state, BrandingLoadState.signedOut);
      expect(controller.stationName, 'Edelycalie');

      controller.dispose();
      await auth.close();
      for (final stream in streams) {
        if (!stream.isClosed) await stream.close();
      }
    });

    test(
      'account transition replaces rather than duplicates the listener',
      () async {
        final auth = StreamController<String?>();
        final streams = <StreamController<Map<String, dynamic>>>[];
        var cancellations = 0;
        final controller = BrandingLifecycleController(
          authChanges: auth.stream,
          brandingSnapshots: () {
            late final StreamController<Map<String, dynamic>> stream;
            stream = StreamController<Map<String, dynamic>>(
              onCancel: () => cancellations++,
            );
            streams.add(stream);
            return stream.stream;
          },
        )..start();

        auth.add('user-a');
        await settle();
        auth.add('user-b');
        await settle();

        expect(streams, hasLength(2));
        expect(cancellations, 1);
        expect(controller.state, BrandingLoadState.loading);

        controller.dispose();
        await auth.close();
        for (final stream in streams) {
          if (!stream.isClosed) await stream.close();
        }
      },
    );

    test('transient error retries without concurrent subscriptions', () async {
      final auth = StreamController<String?>();
      final streams = <StreamController<Map<String, dynamic>>>[];
      final controller = BrandingLifecycleController(
        authChanges: auth.stream,
        retryDelay: Duration.zero,
        brandingSnapshots: () {
          final stream = StreamController<Map<String, dynamic>>();
          streams.add(stream);
          return stream.stream;
        },
      )..start();

      auth.add('user-a');
      await settle();
      streams.single.addError(Exception('temporary network failure'));
      await settle();
      await settle();

      expect(streams, hasLength(2));
      expect(controller.state, BrandingLoadState.loading);
      streams.last.add({'stationName': 'Recovered'});
      await settle();
      expect(controller.state, BrandingLoadState.ready);
      expect(controller.stationName, 'Recovered');

      controller.dispose();
      await auth.close();
      for (final stream in streams) {
        if (!stream.isClosed) await stream.close();
      }
    });

    test('transient error retains confirmed branding until recovery', () async {
      final auth = StreamController<String?>();
      final streams = <StreamController<Map<String, dynamic>>>[];
      final controller = BrandingLifecycleController(
        authChanges: auth.stream,
        retryDelay: Duration.zero,
        brandingSnapshots: () {
          final stream = StreamController<Map<String, dynamic>>();
          streams.add(stream);
          return stream.stream;
        },
      )..start();

      auth.add('user-a');
      await settle();
      streams.single.add({
        'stationName': 'Confirmed Station',
        'stationTagline': 'Confirmed Tagline',
      });
      await settle();

      streams.single.addError(Exception('temporary network failure'));
      await settle();

      expect(controller.state, BrandingLoadState.error);
      expect(controller.hasRemoteBranding, isTrue);
      expect(controller.stationName, 'Confirmed Station');
      expect(controller.stationTagline, 'Confirmed Tagline');

      await settle();
      expect(streams, hasLength(2));
      streams.last.add({
        'stationName': 'Recovered Station',
        'stationTagline': 'Recovered Tagline',
      });
      await settle();

      expect(controller.state, BrandingLoadState.ready);
      expect(controller.stationName, 'Recovered Station');
      expect(controller.stationTagline, 'Recovered Tagline');

      controller.dispose();
      await auth.close();
      for (final stream in streams) {
        if (!stream.isClosed) await stream.close();
      }
    });

    test(
      'initial transient error uses fallback when nothing was confirmed',
      () async {
        final auth = StreamController<String?>();
        final streams = <StreamController<Map<String, dynamic>>>[];
        final controller = BrandingLifecycleController(
          authChanges: auth.stream,
          retryDelay: const Duration(days: 1),
          brandingSnapshots: () {
            final stream = StreamController<Map<String, dynamic>>();
            streams.add(stream);
            return stream.stream;
          },
        )..start();

        auth.add('user-a');
        await settle();
        streams.single.addError(Exception('offline'));
        await settle();

        expect(controller.state, BrandingLoadState.error);
        expect(controller.hasRemoteBranding, isFalse);
        expect(controller.stationName, 'Edelycalie');
        expect(controller.stationTagline, 'Water Refilling Station');

        controller.dispose();
        await auth.close();
        for (final stream in streams) {
          if (!stream.isClosed) await stream.close();
        }
      },
    );

    test('missing branding document clears prior confirmed branding', () async {
      final auth = StreamController<String?>();
      final branding = StreamController<Map<String, dynamic>>();
      final controller = BrandingLifecycleController(
        authChanges: auth.stream,
        brandingSnapshots: () => branding.stream,
      )..start();

      auth.add('user-a');
      await settle();
      branding.add({'stationName': 'Confirmed', 'stationTagline': 'Tagline'});
      await settle();
      branding.add({});
      await settle();

      expect(controller.state, BrandingLoadState.fallback);
      expect(controller.hasRemoteBranding, isFalse);
      expect(controller.stationName, 'Edelycalie');

      controller.dispose();
      await auth.close();
      await branding.close();
    });

    test(
      'account switch clears previous identity before replacement loads',
      () async {
        final auth = StreamController<String?>();
        final streams = <StreamController<Map<String, dynamic>>>[];
        final controller = BrandingLifecycleController(
          authChanges: auth.stream,
          brandingSnapshots: () {
            final stream = StreamController<Map<String, dynamic>>();
            streams.add(stream);
            return stream.stream;
          },
        )..start();

        auth.add('user-a');
        await settle();
        streams.single.add({'stationName': 'Account A', 'stationTagline': 'A'});
        await settle();
        auth.add('user-b');
        await settle();

        expect(streams, hasLength(2));
        expect(controller.state, BrandingLoadState.loading);
        expect(controller.hasRemoteBranding, isFalse);
        expect(controller.stationName, 'Edelycalie');
        expect(controller.stationTagline, 'Water Refilling Station');

        streams.last.add({'stationName': 'Account B', 'stationTagline': 'B'});
        await settle();
        expect(controller.state, BrandingLoadState.ready);
        expect(controller.stationName, 'Account B');

        controller.dispose();
        await auth.close();
        for (final stream in streams) {
          if (!stream.isClosed) await stream.close();
        }
      },
    );

    test('permission error waits for explicit retry', () async {
      final auth = StreamController<String?>();
      final streams = <StreamController<Map<String, dynamic>>>[];
      final controller = BrandingLifecycleController(
        authChanges: auth.stream,
        retryDelay: Duration.zero,
        isPermissionDenied: (error) =>
            error is TestCodedError && error.code == 'permission-denied',
        brandingSnapshots: () {
          final stream = StreamController<Map<String, dynamic>>();
          streams.add(stream);
          return stream.stream;
        },
      )..start();

      auth.add('user-a');
      await settle();
      streams.single.addError(TestCodedError('permission-denied'));
      await settle();
      await settle();
      expect(streams, hasLength(1));
      expect(controller.state, BrandingLoadState.error);

      controller.retry();
      await settle();
      expect(streams, hasLength(2));

      controller.dispose();
      await auth.close();
      for (final stream in streams) {
        if (!stream.isClosed) await stream.close();
      }
    });

    test(
      'permission error clears branding confirmed for the session',
      () async {
        final auth = StreamController<String?>();
        final branding = StreamController<Map<String, dynamic>>();
        final controller = BrandingLifecycleController(
          authChanges: auth.stream,
          isPermissionDenied: (error) =>
              error is TestCodedError && error.code == 'permission-denied',
          brandingSnapshots: () => branding.stream,
        )..start();

        auth.add('user-a');
        await settle();
        branding.add({'stationName': 'Confirmed', 'stationTagline': 'Tagline'});
        await settle();
        branding.addError(TestCodedError('permission-denied'));
        await settle();

        expect(controller.state, BrandingLoadState.error);
        expect(controller.hasRemoteBranding, isFalse);
        expect(controller.stationName, 'Edelycalie');
        expect(controller.stationTagline, 'Water Refilling Station');

        controller.dispose();
        await auth.close();
        await branding.close();
      },
    );

    test('sign-out cancels a pending transient-error retry', () async {
      final auth = StreamController<String?>();
      final streams = <StreamController<Map<String, dynamic>>>[];
      final controller = BrandingLifecycleController(
        authChanges: auth.stream,
        retryDelay: const Duration(milliseconds: 20),
        brandingSnapshots: () {
          final stream = StreamController<Map<String, dynamic>>();
          streams.add(stream);
          return stream.stream;
        },
      )..start();

      auth.add('user-a');
      await settle();
      streams.single.addError(Exception('offline'));
      await settle();
      auth.add(null);
      await settle();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(streams, hasLength(1));
      expect(controller.state, BrandingLoadState.signedOut);

      controller.dispose();
      await auth.close();
      for (final stream in streams) {
        if (!stream.isClosed) await stream.close();
      }
    });

    test('dispose cancels a pending transient-error retry', () async {
      final auth = StreamController<String?>();
      final streams = <StreamController<Map<String, dynamic>>>[];
      final controller = BrandingLifecycleController(
        authChanges: auth.stream,
        retryDelay: const Duration(milliseconds: 20),
        brandingSnapshots: () {
          final stream = StreamController<Map<String, dynamic>>();
          streams.add(stream);
          return stream.stream;
        },
      )..start();

      auth.add('user-a');
      await settle();
      streams.single.addError(Exception('offline'));
      await settle();
      controller.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(streams, hasLength(1));

      await auth.close();
      for (final stream in streams) {
        if (!stream.isClosed) await stream.close();
      }
    });

    test(
      'persistent transient errors have bounded automatic retries',
      () async {
        final auth = StreamController<String?>();
        final streams = <StreamController<Map<String, dynamic>>>[];
        final controller = BrandingLifecycleController(
          authChanges: auth.stream,
          retryDelay: Duration.zero,
          brandingSnapshots: () {
            final stream = StreamController<Map<String, dynamic>>();
            streams.add(stream);
            return stream.stream;
          },
        )..start();

        auth.add('user-a');
        await settle();
        for (var attempt = 0; attempt < 4; attempt++) {
          streams.last.addError(Exception('offline'));
          await settle();
          await settle();
        }

        expect(streams, hasLength(4));
        expect(controller.state, BrandingLoadState.error);

        controller.dispose();
        await auth.close();
        for (final stream in streams) {
          if (!stream.isClosed) await stream.close();
        }
      },
    );
  });
}
