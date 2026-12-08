# VectorCraft Windows thumbnail provider

This COM thumbnail provider lets File Explorer render .vectorcraft documents using their
actual artwork. It copies the document stream supplied by Explorer to a bounded temporary
file, then asks the adjacent vectorcraft-cli.exe to render a transparent PNG. The PNG is
fitted to the requested thumbnail size without stretching.

## Build

From the repository root, run:

    powershell -ExecutionPolicy Bypass -File packaging/windows/thumbnail-provider/build.ps1

The provider targets .NET Framework 4.8 so Explorer can load it through the standard
RegAsm COM shim on supported Windows installations.

## Portable package

Copy VectorCraft.ThumbnailProvider.dll beside vectorcraft-cli.exe and
register-thumbnails.ps1. Run the script once in PowerShell as the same Windows user
who uses Explorer. Administrator rights are not required. To remove the integration:

    .\register-thumbnails.ps1 -Unregister

Restart Explorer or sign out/in if an old thumbnail remains cached. In Folder Options,
turn off "Always show icons, never thumbnails" and use a medium-or-larger icon view.

## Notes

- The handler is per-user and does not change the .vectorcraft document format.
- Existing documents are supported; no resave or migration is required.
- The provider has a 512 MiB input limit and a 30-second render timeout.
- Windows Explorer's thumbnail cache may need clearing after upgrading the provider.
- The MSI registers the provider automatically in the selected install scope under both the file-extension ShellEx key and the SystemFileAssociations fallback used by some Explorer configurations.
  The portable ZIP requires the per-user registration script above.
