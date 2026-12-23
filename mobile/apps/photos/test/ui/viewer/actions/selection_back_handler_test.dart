import "package:dio/dio.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:package_info_plus/package_info_plus.dart";
import "package:photos/core/configuration.dart";
import "package:photos/models/gallery_type.dart";
import "package:photos/models/selected_files.dart";
import "package:photos/service_locator.dart";
import "package:photos/ui/viewer/actions/file_selection_overlay_bar.dart";
import "package:photos/ui/viewer/gallery/state/gallery_boundaries_provider.dart";
import "package:photos/ui/viewer/gallery/state/gallery_files_inherited_widget.dart";
import "package:photos/ui/viewer/gallery/state/selection_state.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    ServiceLocator.instance.init(
      preferences,
      Dio(),
      Dio(),
      Dio(),
      PackageInfo(
        appName: "Photos",
        packageName: "photos",
        version: "1.0.0",
        buildNumber: "1",
      ),
    );
    try {
      await Configuration.instance.init(preferences);
    } catch (_) {}
  });

  testWidgets("back closes one page however many tabs are open", (
    tester,
  ) async {
    final selected = SelectedFiles();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const Text("home")),
    );
    navigator.currentState!
        .push(MaterialPageRoute<void>(builder: (_) => const Text("albums")))
        .ignore();
    await tester.pumpAndSettle();
    navigator.currentState!
        .push(
          MaterialPageRoute<void>(
            builder: (_) => SelectionBackHandler(
              selected,
              child: Column(
                children: [
                  for (var tab = 0; tab < 3; tab++)
                    GalleryBoundariesProvider(
                      child: GalleryFilesState(
                        child: SelectionState(
                          selectedFiles: selected,
                          child: FileSelectionOverlayBar(
                            GalleryType.localFolder,
                            selected,
                            handleBack: false,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        )
        .ignore();
    await tester.pumpAndSettle();
    expect(find.byType(FileSelectionOverlayBar), findsNWidgets(3));

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(FileSelectionOverlayBar), findsNothing);
    expect(find.text("albums"), findsOneWidget);
  });
}
