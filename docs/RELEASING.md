# Releasing

## Once

| Where | What to do |
| --- | --- |
| [Visual Studio Marketplace](https://marketplace.visualstudio.com/manage) | Create the publisher `ravenls`. If the name is taken, change `publisher` in `editors/vscode/package.json`. Then [allow this repository to publish](#publishing-to-visual-studio-code) |
| [Open VSX](https://open-vsx.org) | Create the namespace with the same name and an access token, for Cursor and VSCodium |
| [JetBrains Marketplace](https://plugins.jetbrains.com) | Create a vendor profile, and [a certificate for signing](https://plugins.jetbrains.com/docs/intellij/plugin-signing.html). Then [set up signing and uploads](#publishing-to-the-jetbrains-marketplace) |

## Every release

1. Set the version in `editors/vscode/package.json`, `editors/vscode/package-lock.json` and `src/server/server.odin`. The unit tests fail if the server and the extension differ. The JetBrains plugin takes it from `package.json`.
2. Add the changes to `editors/vscode/CHANGELOG.md` and to `change-notes` in `editors/jetbrains/src/main/resources/META-INF/plugin.xml`.
3. Merge, then tag the commit as `v<version>` and push the tag. The release workflow builds the packages and drafts a GitHub release with them.
4. Download them, install one of each, and publish the draft. This also publishes to the Visual Studio and JetBrains Marketplaces, once they are set up.
5. Publish to Open VSX:

```sh
npx ovsx publish ravenls-darwin-arm64.vsix -p <token>
npx ovsx publish ravenls-linux-x64.vsix -p <token>
```

## Publishing to Visual Studio Code

The publish workflow uses [trusted publishing](https://code.visualstudio.com/api/working-with-extensions/publishing-extension), so there is no token to store or renew. Once the publisher is approved:

1. On the [publisher's page](https://marketplace.visualstudio.com/manage), choose **Trusted Publishing** and create a policy with the repository owner `pnarimani`, the repository `RavenLS`, the workflow `publish.yml` and no environment.
2. In the repository on GitHub, under **Settings > Secrets and variables > Actions > Variables**, set `PUBLISH_VSCODE` to `true`.

Without the variable, publishing a release leaves the Marketplace alone. Pre-releases are never published. To publish a release that already exists, or to try again, run the **Publish** workflow and enter its tag. Packages that are on the Marketplace already are skipped.

## Publishing to the JetBrains Marketplace

The first version has to be uploaded on the website, where it is reviewed: choose **Upload plugin**, pick `ravenls-jetbrains.zip` from the GitHub release, and give the zlib licence and the address of this repository.

For the versions after it, in the repository on GitHub under **Settings > Secrets and variables > Actions**:

1. Add the secret `PUBLISH_TOKEN` with a token from **My Tokens** in your Marketplace profile.
2. Set the variable `PUBLISH_JETBRAINS` to `true`.

To sign the plugin, also add the secrets `CERTIFICATE_CHAIN`, `PRIVATE_KEY` and `PRIVATE_KEY_PASSWORD`. The release workflow signs the zip when they exist. This makes the key and the certificate:

```sh
openssl genpkey -aes-256-cbc -algorithm RSA -out private.pem -pkeyopt rsa_keygen_bits:4096
openssl req -new -x509 -days 365 -key private.pem -out chain.crt
```

Keep `private.pem` out of the repository.

A version can only be uploaded once. Pre-releases are not uploaded.

## Packages on your computer

`make vsix` and `make jetbrains-zip` build packages with the server for your computer only. `make package-test` checks them.
