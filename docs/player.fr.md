# Le lecteur

Le lecteur occupe le bas de la fenêtre et monte quand la musique démarre. La file **À l'écoute** est une colonne à droite de chaque page : vous ne quittez jamais la page où vous êtes pour écouter. **L** replie la file en une bande étroite, ou la rouvre.

## Lancer l'écoute

- Double-cliquez sur un morceau, ou cliquez sur **Lire** sur un album, un artiste, un genre ou une playlist. **Aléatoire** joue ce que la page montre dans un ordre tiré au sort.
- **Lire ensuite** et **Ajouter à la file d'attente**, dans le menu d'un album ou d'un morceau, gardent ce qui joue.
- Glissez des morceaux ou des albums vers la colonne de la file. Un trait indique où ils seront insérés. Déposés sur le lecteur lui-même, ils jouent tout de suite.
- Ouvrez un fichier depuis le Finder avec TuneMender : MP3, M4A, FLAC, WAV, AIFF, CAF et AAC, les formats que ffmpeg décode (voir plus bas), ainsi que les playlists M3U, M3U8 et PLS. Si TuneMender était fermé, le petit lecteur apparaît seul et joue le fichier. Un bouton de sa barre de titre ouvre la grande fenêtre.

Les touches lecture, suivant et précédent du clavier et les boutons d'un casque commandent le lecteur. Le Centre de contrôle montre le morceau, sa pochette et sa position.

macOS ne sait pas décoder Ogg Vorbis, Opus, WMA, Monkey's Audio, WavPack, Musepack, TTA, TAK, DSD, AC-3, DTS, MP2 ni l'audio Matroska. ffmpeg les décode pendant la lecture : rien n'est copié sur le disque et le morceau démarre tout de suite. Sans ffmpeg, ces morceaux restent grisés. Ogg et Opus font partie de la collection ; les autres se lisent quand on les ouvre depuis le Finder ou qu'une playlist les nomme.

## La file

- Un clic choisit une ligne, un double clic la joue. Maintenez **⌘** ou **⇧** pour en choisir plusieurs, et glissez-les pour les réordonner.
- **⌫** retire la sélection. Sous le pointeur, une ligne montre un cœur et une croix. Un clic droit propose lire, favori et retirer.
- **Vider** conserve le morceau en cours. **Aléatoire** change l'ordre de lecture, pas l'ordre des lignes.
- **Enregistrer comme playlist…** garde les morceaux de la collection, dans cet ordre.
- **⌘Z** annule un retrait, un vidage, un réordonnement ou un ajout. **⇧⌘Z** le rétablit. La musique n'est pas coupée tant que le morceau en cours figure dans la file remise.

## Favoris et Historique

Un cœur dans le lecteur et sur les lignes de morceaux marque un favori. Deux listes se placent au-dessus de vos playlists :

- **Favoris** contient les morceaux que vous avez marqués.
- **Historique** reçoit un morceau dès que la moitié, ou quatre minutes, en a été écoutée.

Les deux se lisent, se mélangent et s'envoient sur un support comme une playlist. Elles gardent aussi les fichiers ouverts depuis le Finder qui ne sont dans aucune collection, tant que le fichier existe. Rien n'est écrit dans les fichiers de musique.

## Les playlists en M3U

**Exporter en M3U…**, dans le menu Fichier et dans le menu d'une playlist, écrit un fichier `.m3u8` que lisent les autres lecteurs et les autoradios. Les Favoris et l'Historique s'exportent de la même façon.

Pour importer un fichier `.m3u`, `.m3u8` ou `.pls`, passez par le menu Fichier ou faites un clic droit sur **Nouvelle playlist**. Les morceaux que la collection contient deviennent une playlist. TuneMender indique combien n'ont pas été trouvés.

## Paroles

Le bouton **Paroles** du lecteur affiche les paroles du morceau quand son fichier les porte dans ses tags, ou quand un fichier `.lrc` du même nom se trouve à côté. Les paroles horodatées suivent la musique. Cliquez sur une ligne pour y aller. Rien n'est cherché sur Internet.

## Scènes, grand lecteur, lecteur détaché

- **V** ouvre le grand lecteur, avec la scène pour page. **F** ouvre la scène en plein écran. **Échap** en sort.
- Le bouton des scènes du lecteur ouvre un menu : scène dans cette fenêtre, en plein écran, ou dans une nouvelle fenêtre de scène à glisser sur un autre écran.
- **Détacher le lecteur** le sort de la fenêtre dans un module large et bas. Sa file se colle dessous ou à sa droite, flotte seule, ou se cache.

## Réglages

Le son se règle dans **Réglages › Son** :

| Réglage | Ce qu'il fait |
|---|---|
| **Égaliseur** | Dix bandes et des préréglages (Plus de basses, Voix, Rock…). Monter une bande baisse d'autant le volume général, pour que rien ne sature. |
| **Sortie son du lecteur** | Envoie le lecteur sur une carte son, une enceinte ou un casque pendant que le reste du Mac garde sa sortie. Si cette sortie est débranchée, la musique continue sur celle du système. |
| **Fondu entre les morceaux** | Arrêt, ou 1 à 12 secondes. **Pas dans un album** laisse les morceaux d'un même album enchaînés, comme sur le disque. |
| **Égaliser le volume entre les morceaux** | Applique la correction enregistrée dans les fichiers (ReplayGain, Sound Check). Les morceaux forts sont baissés. Un morceau sans correction joue tel quel. |

Dans **Réglages › Général**, sous **Lecteur** :

| Réglage | Ce qu'il fait |
|---|---|
| **Reprendre où j'en étais** | Au lancement, le lecteur retrouve sa file, son morceau et sa position, en pause. |
| **Garder un historique de ce que j'écoute** | Décoché, plus rien n'est ajouté à l'Historique. |
| **Garder le lecteur détaché au-dessus des autres fenêtres** | Le lecteur détaché reste au-dessus des autres applications. |

## Touches

| Touche | Action |
|---|---|
| **Espace** | Pause ou reprise |
| **←** / **→** | Reculer ou avancer dans le morceau |
| **⌘←** / **⌘→** | Morceau précédent ou suivant |
| **L** | Replier ou rouvrir la file |
| **V** | Grand lecteur |
| **F** | Scène en plein écran |
| **⇧P** | Nouvelle fenêtre de scène |
| **⇧F** | Fermer les fenêtres de scène, ou les rouvrir |
| **M** | Mixage |
| **⌘Z** / **⇧⌘Z** | Annuler, rétablir |
