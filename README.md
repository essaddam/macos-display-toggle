# macOS Display Toggle

Éteins la dalle de ton MacBook avec **Ctrl + Option + Command + E**. Le bureau passe sur un écran externe ou sur un écran virtuel. Appuie de nouveau sur le même raccourci pour rallumer la dalle.

- **Avec un écran ou un dongle HDMI**, le bureau utilise la sortie externe. Si celle-ci recopie la dalle, la bascule met fin à la recopie vidéo.
- **Sans écran externe**, l’utilitaire crée un écran virtuel 1920 × 1080 avec les frameworks macOS. Il le ferme après le rallumage de la dalle.

L’utilitaire utilise les réglages de veille et de verrouillage en place.

## Réglages

Clique sur l’icône d’ordinateur portable dans la barre des menus, puis sur **Réglages…**. Tu peux aussi ouvrir **Display Toggle** dans le Finder. L’option **Basculer la dalle** du menu exécute la bascule tout de suite.

- **Raccourci** permet d’enregistrer une autre combinaison. Utilise une lettre ou un chiffre avec Commande ou Contrôle.
- **Extinction après inactivité** propose un délai de 1 à 60 minutes. Elle est désactivée par défaut. Après une extinction automatique, une nouvelle action au clavier ou à la souris rallume la dalle. Après une extinction manuelle, utilise le raccourci pour la rallumer.

## Installation

L’installation demande un MacBook Apple Silicon sous macOS 14 ou ultérieur, une session graphique ouverte et les outils en ligne de commande de Xcode. L’utilitaire a été testé sur un MacBook Air M4 sous macOS 27.3.

Depuis la racine du dépôt, lance la commande suivante. Elle compile l’utilitaire et l’enregistre comme agent de ta session macOS. Si les outils de compilation manquent, lance `xcode-select --install`.

```sh
./install.sh
```

L’app est installée dans `~/Applications`. Le menu est disponible dans la session en cours et se recharge à la connexion. Si une autre application occupe la combinaison, choisis un autre raccourci depuis le menu. Le journal de l’agent est dans `~/Library/Logs/macos-display-toggle.log`.

La commande suivante compile l’exécutable dans `build/`.

```sh
./install.sh --build-only
```

## Rallumage depuis un terminal

Depuis un terminal dans la session graphique ou une connexion distante déjà configurée, lance cette commande.

```sh
~/.local/bin/macos-display-toggle on
```

En mode HDMI, rallume la dalle avant de débrancher le dongle.

## Désinstallation

Rallume la dalle, décharge l’agent, puis place ses fichiers dans la Corbeille.

```sh
launchctl bootout "gui/$(id -u)/com.macos-display-toggle.hotkey"
trash ~/Library/LaunchAgents/com.macos-display-toggle.hotkey.plist
trash ~/.local/bin/macos-display-toggle
trash ~/Applications/'Display Toggle.app'
```

## Compatibilité

La déconnexion de la dalle et la création de l’écran virtuel utilisent des API privées de macOS. Après une mise à jour, vérifie les deux bascules avant de les utiliser sur un Mac sans écran physique de secours. [Référence des interfaces d’écran virtuel](https://chromium.googlesource.com/chromium/src/+/HEAD/ui/display/mac/test/virtual_display_util_mac.mm)
