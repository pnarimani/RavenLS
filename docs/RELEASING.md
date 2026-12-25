# Releasing

## Once

| Where | What to do |
| --- | --- |
| [Visual Studio Marketplace](https://marketplace.visualstudio.com/manage) | Create the publisher `ravenls`. If the name is taken, change `publisher` in `editors/vscode/package.json` |
| [Open VSX](https://open-vsx.org) | Create the namespace with the same name and an access token, for Cursor and VSCodium |
| [JetBrains Marketplace](https://plugins.jetbrains.com) | Create a vendor profile, and [a certificate for signing](https://plugins.jetbrains.com/docs/intellij/plugin-signing.html) |

## Every release

1. Set the version in `editors/vscode/package.json`, `editors/vscode/package-lock.json` and `src/server/server.odin`. The unit tests fail if the server and the extension differ. The JetBrains plugin takes it from `package.json`.
2. Add the changes to `editors/vscode/CHANGELOG.md` and to `change-notes` in `editors/jetbrains/src/main/resources/META-INF/plugin.xml`.
3. Merge, then tag the commit as `v<version>` and push the tag. The release workflow builds the packages and drafts a GitHub release with them.
4. Download them, install one of each, and publish the draft.
5. Publish to the marketplaces:

```sh
npx vsce publish --azure-credential --packagePath ravenls-darwin-arm64.vsix ravenls-linux-x64.vsix
npx ovsx publish ravenls-darwin-arm64.vsix -p <token>
npx ovsx publish ravenls-linux-x64.vsix -p <token>
```

Upload `ravenls-jetbrains.zip` on the JetBrains Marketplace website. The first upload has to be made there and is reviewed.

## Packages on your computer

`make vsix` and `make jetbrains-zip` build packages with the server for your computer only. `make package-test` checks them.
