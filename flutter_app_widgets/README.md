# Flutter app pages

`fmlink_app_widgets` exposes the seven ready-made pages and `AppsCatalog` through `package:fmlink_app_widgets/fmlink_app_widgets.dart`. Your Flutter app owns navigation, connection, and permissions. Pass a connected `CvStreamSession` and the host's output permission to a page:

```dart
import 'package:fmlink_app_widgets/fmlink_app_widgets.dart';
import 'package:fmlink_sdk/fmlink_sdk.dart';

LifePage buildLifePage(CvStreamSession session) =>
    LifePage(session: session, canWrite: true);
```

Pass an `AppDrafts` instance to `AppsCatalog` to keep edits when users leave and reopen a page. Dispose of the drafts when the host closes. Instrument pages can use the default [native inputs](../instrument_inputs/README.md) or accept input stream functions from the host.

The pages build on the [app API](../apps/README.md). Flutter bundles previews from `assets/previews/`. Name each image after the lowercase app title.

Hosts that reuse the pages' controls and styling can import `package:fmlink_app_widgets/fmlink_app_chrome.dart`. The main page entry point stays `package:fmlink_app_widgets/fmlink_app_widgets.dart`.
