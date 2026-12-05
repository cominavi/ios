# C104 demo catalog

Demo data opens a C104 catalog through the same catalog data layer used for Circle.ms downloads. Where the two SQLite files come from depends on the build:

| Build | Source |
| --- | --- |
| Debug | Read-only from the app bundle (`ComiNavi/Resources/DemoCatalogs/C104`), offline. |
| Staging | Downloaded from the service's review-demo catalog (`/api/v2/review-demo/catalogs/c104/v2`), like TestFlight. Staging bundles the files but does not read them, so it tests the download path that reviewers use. |
| TestFlight | Downloaded from the service. The files are excluded from the bundle (`EXCLUDED_SOURCE_FILE_NAMES`). |

`DemoCatalogSource.bundledResourceDirectory` makes the choice: in Debug it returns the bundle's resource directory when both `demo-c104-main.sqlite` and `demo-c104-images.sqlite` are in it, and `nil` (download) otherwise.

The files are Git LFS objects. A checkout without LFS has pointer files in their place, so run `git lfs pull` before building Debug.

Regenerate them from the archived production data with:

```sh
Scripts/prepare-demo-catalog.sh \
  /absolute/path/to/archived-productiondata
```

The main database retains the complete C104 catalog. The image database retains every circle cut and all shared images (cover art, venue maps, and genre overlays), so Demo data exercises the same image-loading behavior as a downloaded catalog.

If the generated SQLite files intentionally change, update their SHA-256 fingerprints in `DemoCatalogSource`; those fingerprints also invalidate the derived map index. The bundled files are checked against the local fingerprints, and the downloads against the remote ones.

Use the `-cominavi-demo-data` launch argument to start directly in Demo data during automated testing. Every Debug scenario (`-cominavi-scenario <name>`, see [agent-debugging.md](agent-debugging.md)) implies it. Use `-cominavi-circlems-data` when an authenticated integration test must ignore the persisted choice. A user can also choose Demo data on the login screen or switch data sources from Profile.
