# Le lecteur

Le lecteur occupe le bas de la fenêtre et monte quand la musique démarre. La file **À l'écoute** est une colonne à droite de chaque page : vous ne quittez jamais la page où vous êtes pour écouter. **L** replie la file en une bande étroite, ou la rouvre.

## Lancer l'écoute

- Double-cliquez sur un morceau, ou cliquez sur **Lire** sur un album, un artiste, un genre, une décennie, un dossier ou un compositeur, ou une playlist. **Aléatoire** joue ce que la page montre dans un ordre tiré au sort.
- **Lire ensuite** et **Ajouter à la file d'attente**, dans le menu d'un album ou d'un morceau, gardent ce qui joue.
- Glissez des morceaux ou des albums vers la colonne de la file. Un trait indique où ils seront insérés. Déposés sur le lecteur lui-même, ils jouent tout de suite.
- Ouvrez un fichier depuis le Finder avec TuneMender : MP3, M4A, FLAC, WAV, AIFF, CAF et AAC, les formats que ffmpeg décode (voir plus bas), les playlists M3U, M3U8, PLS, XSPF, WPL et ASX, et les feuilles CUE. Si TuneMender était fermé, le petit lecteur apparaît seul et joue le fichier. Un bouton de sa barre de titre ouvre la grande fenêtre.

Les touches lecture, suivant et précédent du clavier et les boutons d'un casque commandent le lecteur. Le Centre de contrôle montre le morceau, sa pochette et sa position.

macOS ne sait pas décoder Ogg Vorbis, Opus, WMA, Monkey's Audio, WavPack, Musepack, TTA, TAK, DSD, AC-3, DTS, MP2 ni l'audio Matroska. ffmpeg les décode pendant la lecture : rien n'est copié sur le disque et le morceau démarre tout de suite. Sans ffmpeg, ces morceaux restent grisés dans la file. Tous font partie de la collection, comme WAV, AIFF, CAF, AAC et M4B, que macOS lit lui-même.

## La musique dans le Finder

Choisissez **Services › Lire avec TuneMender** pour écouter la sélection ou **Ajouter à la file de TuneMender** pour laisser jouer le morceau en cours. Au lancement, les deux services attendent le retour de la file enregistrée. Si la file est vide, le premier morceau ajouté reste en pause, prêt à jouer. Les services n’importent ni habillages ni visualisations.

Vous pouvez aussi déposer un dossier sur l’icône du Dock. Le Finder propose parfois **Ouvrir avec** sur les dossiers. TuneMender parcourt chaque dossier par ordre de nom, sous-dossiers compris, et retient les fichiers audio et les feuilles CUE. Une feuille peut désigner des fichiers hors du dossier. Les éléments masqués, les paquets et les liens symboliques sont ignorés. Pour une sélection, TuneMender examine au plus 100 000 entrées et retient jusqu’à 20 000 fichiers audio ou feuilles CUE. Il lit jusqu’à 5 000 entrées par playlist. Après suppression des doublons, 5 000 morceaux au plus rejoignent la file. Un message signale toute lecture partielle.

Ouvrez un fichier `.tmviz` pour confirmer l’ajout d’une visualisation. Pour un `.tmskin`, TuneMender vérifie l’habillage de la cabine et demande confirmation avant de remplacer un fichier. TuneMender est prioritaire pour ces deux formats. Si vous avez choisi une autre application dans le Finder, votre choix reste prioritaire.

## Signets et raccourcis globaux

Le menu **Signets** garde le morceau actuel ou un lien web. Un clic droit sur une sélection de la file ajoute plusieurs morceaux. Dans la liste, vous pouvez les renommer, les réordonner par glisser-déposer, les retirer, les lire, les ajouter à la file ou retrouver un fichier déplacé. Chaque piste CUE et chaque morceau d’un jeu conserve son identité. Un lien web s’ouvre dans le navigateur quand vous le choisissez.

Dans **Réglages › Général**, activez **Raccourcis globaux**. Maintenez Contrôle et Option avec X pour lire, C ou Espace pour alterner lecture et pause, V pour arrêter, Z ou Gauche pour le morceau précédent, B ou Droite pour le suivant, Haut et Bas pour le volume et M pour couper le son. La liste affiche les touches de votre clavier. Chaque ligne permet de changer ou désactiver son raccourci et signale les conflits. Ces commandes laissent la régie à l’antenne.

## La collection

La collection se parcourt de six façons, avec les mêmes gestes : **Albums**, **Artistes**, **Genres**, **Années**, **Dossiers** et **Compositeurs**. Cliquez sur une famille, une décennie, un dossier ou un compositeur pour voir ses albums, puis sur un album pour voir ses morceaux ; la flèche de retour remonte d'un niveau.

- **Années** range les albums par décennie, la plus récente d'abord, et ceux dont l'année est inconnue sous **Sans année**.
- **Dossiers** suit l'arborescence du disque, telle qu'elle est, pour chaque emplacement de la collection ; un dossier qui n'a qu'un sous-dossier et aucun album est montré avec lui (« Rock / 70s »).
- **Compositeurs** lit l'étiquette `COMPOSER` ; une étiquette nommant plusieurs compositeurs (« Bach ; Mozart », « Bach / Mozart ») compte pour chacun. Un index fait avant la lecture des compositeurs les montre au fil des relectures des fichiers : **Tout relire**, dans Réglages › Collection, relit toute la collection une fois et les trouve tous.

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

## Les autres formats audio

WAV, AIFF, AIFC, CAF, AAC et M4B sont lus par macOS. WMA, Monkey's Audio, WavPack, TTA, TAK, Musepack, l'audio Matroska, AC-3, E-AC-3, DTS, DSD (DSF et DFF), MP2, AU, AMR, Speex, Shorten et Ogg (`oga`) sont lus par ffmpeg. Tous font partie de la collection : les titres, artistes, albums, numéros, années, genres et compositeurs sont lus dans leurs étiquettes, et leur durée est mesurée. Les fichiers lus par ffmpeg sont interrogés une fois, hors du fil principal et quatre au plus à la fois ; un fichier inchangé n'est pas interrogé de nouveau. Un fichier Matroska qui contient de la vidéo est laissé de côté.

Ces formats ne s'écrivent pas : rien n'est modifié dans leurs fichiers, et les outils qui corrigent les étiquettes, les pochettes, les noms et les numéros les laissent de côté sans erreur. Envoyer un album sur un support transforme chacun d'eux en MP3. Une image posée dans le dossier (`cover.jpg`, `front.jpg`, `folder.jpg`…) sert de pochette ; une image incrustée dans un fichier lu par ffmpeg n'est pas extraite. Sans ffmpeg capable de lire le format, le morceau est quand même listé sous le nom de son fichier et sera lu quand un tel ffmpeg sera là.

## Les feuilles CUE

Un album tenu dans un seul fichier audio et une feuille `.cue` s'affiche comme les pistes de la feuille : titre, artiste, album, numéro, année et genre viennent de la feuille. Chaque piste joue de son `INDEX 01` au début de la suivante, ou à la fin du fichier ; la position et la durée affichées sont celles de la piste, et un déplacement ou une boucle reste dans ses bornes. Deux pistes voisines du même fichier s'enchaînent sans blanc : le fichier n'est pas rechargé.

La feuille peut nommer son fichier avec une autre extension (`.wav` écrit, `.flac` présent). Un fichier n'utilise qu'une feuille ; si plusieurs le nomment, la première par ordre alphabétique est lue. Une feuille dont le fichier manque est ignorée, tout comme une feuille qui ne décrit qu'une piste : le fichier reste alors une piste unique. `INDEX 00` est ignoré, plusieurs lignes `FILE` sont lues, les lignes inconnues sont sautées, et le texte est en UTF-8 (avec ou sans BOM) ou en Windows-1252. Une feuille `.cue` ouverte depuis le Finder met ses pistes dans la file.

Chaque piste d'une feuille devient son propre MP3 vers un support, découpé à son passage et étiqueté d'après la feuille. Le fichier audio et la feuille ne sont jamais modifiés. Les outils qui corrigent les étiquettes, les pochettes, les noms et les numéros laissent ces pistes de côté sans erreur. Une image posée dans le dossier (`cover.jpg`, `front.jpg`, `folder.jpg`…) sert de pochette.

## Les playlists

**Exporter en M3U…**, dans le menu Fichier et dans le menu d'une playlist, écrit un fichier `.m3u8` que lisent les autres lecteurs et les autoradios. Les Favoris et l'Historique s'exportent de la même façon.

Pour importer un fichier `.m3u`, `.m3u8`, `.pls`, `.xspf` (XSPF), `.wpl` (WPL) ou `.asx` (ASX), passez par le menu Fichier ou faites un clic droit sur **Nouvelle playlist**. Les morceaux que la collection contient deviennent une playlist. Les chemins sont lus comme le fichier les écrit : relatifs à la playlist, absolus, en URL `file://` ou avec des séparateurs Windows. TuneMender indique combien de morceaux n'ont pas été trouvés et combien de liens `http` ont été ignorés.

## Réseau local et multimédia

Dans **Réglages › Réseau local**, activez séparément les [serveurs musicaux](097-servers.md) et la [télécommande web](097-remote.md). Cette dernière est expérimentale. Le trousseau du Mac doit contenir une identité HTTPS pour son adresse privée, avec un certificat reconnu sur les deux appareils. Scannez le QR code ou saisissez le code à la main. Comparez les six chiffres avant d’autoriser le téléphone. N’ignorez jamais un avertissement de certificat.

Sur le téléphone, choisissez la bibliothèque et recherchez un titre, un artiste ou un album. Touchez **▶** pour écouter un morceau ou **＋** pour l’ajouter à la file. Vous pouvez dicter du texte avec le clavier. Un bouton micro supplémentaire apparaît si le navigateur dispose de la reconnaissance vocale locale dans votre langue. Vous pouvez corriger le texte avant de choisir un morceau.

Ouvrez les [morceaux MIDI et les vidéos](097-media.md) depuis le Finder. La fenêtre vidéo permet de choisir une piste audio et des sous-titres. Dans **Fenêtre**, ouvrez les modules de pochette, paroles, minuterie, amélioration audio et [Studio](097-studio.md). Ils s’attachent à chaque bord du mini lecteur. Le Studio partage l’image du lecteur et propose des raccourcis AVS, le cube GOOM, le mode Retina de MilkDrop et l’import de packs locaux. Le lecteur accepte aussi les habillages HD MacAmp au format `.msz`.

## Informations du fichier et son

Sur un MP3 de la file ou de la bibliothèque, faites un clic secondaire puis ouvrez **Informations du fichier**. Cette commande existe aussi dans la liste Classic. Comparez les deux versions ID3 et copiez un champ dans un sens ou dans l’autre. **Enregistrer une copie** exige un nouveau nom. **Modifier l’original** demande de confirmer le fichier et les champs. Vérifiez les avertissements d’encodage et de longueur. Une sauvegarde complète est conservée sur le Mac. Vous pouvez annuler l’écriture dans cette fenêtre. Un fichier utilisé par le lecteur, distant, accessible par un lien ou découpé par une feuille CUE reste en lecture seule.

Dans les réglages du son, mémorisez une courbe d’égaliseur par genre. Le réglage de l’album reste prioritaire, suivi du genre puis de la courbe générale. Le module **Amélioration audio** règle la fidélité, l’ambiance, la largeur stéréo, le renforcement dynamique et les basses pour le casque ou les enceintes. Les platines du mixeur gardent leur propre réglage de niveau.

## Paroles

Le bouton **Paroles** du lecteur affiche les paroles du morceau quand son fichier les porte dans ses tags, ou quand un fichier `.lrc` du même nom se trouve à côté. Les paroles horodatées suivent la musique. Cliquez sur une ligne pour y aller. Si les paroles manquent, lancez une recherche LRCLIB. La recherche automatique est facultative. Elle transmet le titre, l’artiste, la durée et l’album s’il est connu.

## Visualisations, grand lecteur, mini lecteur

- **V** ouvre le grand lecteur, avec la visualisation pour page. **F** ouvre la visualisation en plein écran. **Échap** en sort.
- Le bouton des visualisations du lecteur ouvre un menu : visualisation dans cette fenêtre, en plein écran, ou dans une nouvelle fenêtre de visualisation à glisser sur un autre écran.
- Au premier lancement, choisissez la fenêtre principale ou le mini lecteur seul. Vous pourrez changer ce choix dans **Réglages › Général**. Fermer la question ouvre la fenêtre principale et reporte le choix.
- **Détacher le lecteur** ouvre le mini lecteur. Glissez la file ou l'égaliseur par sa barre de titre sur l'un des quatre côtés du lecteur ou de l'autre module déjà accroché. Si l'écran est trop petit, la disposition choisie revient dès que la place le permet.
- Le bouton de fenêtre masque ou rappelle la fenêtre principale. Quand le mini lecteur est seul, sa croix le range et la musique continue. Cliquez sur l'icône du Dock pour retrouver la fenêtre principale avec le lecteur intégré.
- Un clic droit sur la barre de titre ou le menu d'options Classic donne accès à **Garder au-dessus des autres fenêtres**. Cette option est activée par défaut.
- Le mini lecteur peut porter un habillage Classic (`.wsz`) : voir [Habillages Classic](classic-skins.fr.md).

### MilkDrop, GOOM et AVS

Dans le grand lecteur ou en plein écran, appuyez sur **S**. Parcourez les onglets, cherchez un nom ou un dossier et choisissez un résultat. **Échap** ferme la liste sans changer la visualisation. Les flèches et les changements automatiques restent dans le moteur choisi. Sélectionnez **TuneMender** pour retrouver les scènes Metal. Dans **Réglages › Visualisations**, vous pouvez aussi changer de moteur et retrouver le dernier préréglage qui a fonctionné.

- **MilkDrop (projectM)** propose trois créations originales et nécessite l’accélération graphique OpenGL 4.1.
- **GOOM** enchaîne les effets automatiquement. Chacune des huit commandes déclenche un effet une fois, puis la séquence continue.
- **AVS** propose 35 préréglages classiques. Le fondu entre deux préréglages dure deux secondes de lecture.

Ouvrez le dossier depuis **S** ou **Réglages › Visualisations**. Pour ajouter une collection comme Cream of the Crop, décompressez l’archive et copiez ses fichiers `.milk` et leurs sous-dossiers dans `~/Library/Application Support/TuneMender/MilkDrop/`. Déposez les fichiers binaires `.avs` (0.1 ou 0.2) dans le dossier voisin `AVS/`. Actualisez la liste. L’application ne télécharge rien pour ces moteurs. Elle ignore les liens symboliques, y compris vers des dossiers, les éléments masqués et les paquets. Chaque fichier peut peser jusqu’à 2 Mio. La recherche se limite à 20 000 préréglages, 100 000 entrées et 32 niveaux par arborescence.

Utilisez uniquement des préréglages de confiance. Le moteur tourne dans un processus distinct pour limiter les effets d’un plantage. Il ne dispose pas d’un bac à sable de sécurité. Les images et polices externes, les modules natifs (SVP), Convolution, Texer II et Text sont indisponibles. Un préréglage qui en dépend peut avoir un autre aspect ou échouer. Si le moteur s’arrête, le lecteur revient à Metal et la musique continue. Choisissez à nouveau le moteur pour réessayer. Si OpenGL était indisponible, réessayez dans les Réglages.

L’image suit le signal stéréo du lecteur avant son égaliseur final ou le mixage de la salle quand la régie est à l’antenne. Les fenêtres qui suivent le lecteur partagent une image recadrée à leur format. Les fenêtres fixes et indépendantes conservent leurs scènes natives. La pause fige l’image. Masquer ou fermer la dernière grande vue arrête le moteur.

## L'égaliseur

Le bouton **Égaliseur** du lecteur, du grand lecteur et du mini lecteur ouvre ses dix bandes et son préampli ; quand rien ne joue, le bouton **Égaliseur** de **Réglages › Son** ouvre les mêmes réglages. Monter une bande baisse d'autant le volume général, pour que rien ne sature. La courbe au-dessus des bandes montre leur réponse combinée, préampli compris.

Quand un morceau d'un album joue, un interrupteur sous les bandes, **Garder ce réglage pour cet album**, range la courbe entendue pour cet album, dont le nom est écrit à côté. Elle revient d'elle-même à chacun de ses morceaux, et le mot **Réglage de l'album** le dit près du titre. Éteint, le réglage de l'album est oublié et les curseurs retrouvent le réglage du genre, puis le réglage général à défaut. Rien n'est proposé pour un fichier ouvert du Finder qui ne nomme aucun album. Les réglages sont gardés dans `album-sound.json`, dans le dossier de l'application, et jamais dans la musique.

## Réglages

Le son se règle dans **Réglages › Son** :

| Réglage | Ce qu'il fait |
|---|---|
| **Égaliseur** | Dix bandes et des préréglages (Plus de basses, Voix, Rock…). Monter une bande baisse d'autant le volume général, pour que rien ne sature. |
| **Sortie son du lecteur** | Envoie le lecteur sur une carte son, une enceinte ou un casque pendant que le reste du Mac garde sa sortie. Si cette sortie est débranchée, la musique continue sur celle du système. |
| **Casque** | **Doux** ou **Fort** : amène un peu de chaque côté dans l'autre, comme le font des enceintes. Pour les vieux disques dont les instruments sont très à gauche ou très à droite. Le son au centre garde son niveau. |
| **Fondu entre les morceaux** | Arrêt, ou 1 à 12 secondes. **Pas dans un album** laisse les morceaux d'un même album enchaînés, comme sur le disque. |
| **Égaliser le volume entre les morceaux** | Choisissez le mode désactivé, par morceau ou par album. Le lecteur privilégie les tags de volume. Pour un album, il vérifie leur cohérence ou mesure ensemble les morceaux indexés. À défaut, il utilise les morceaux du même album dans la file. La mesure et l’amplification des morceaux faibles sont facultatives. L’amplification exige une marge suffisante avant saturation. |

Dans **Réglages › Général**, sous **Lecteur** :

| Réglage | Ce qu'il fait |
|---|---|
| **Reprendre où j'en étais** | Au lancement, le lecteur retrouve sa file, son morceau et sa position, en pause. |
| **Reprendre les longs morceaux là où on les a laissés** | Allumé par défaut : un morceau de 20 minutes ou plus reprend un peu avant la place où il a été laissé. Un message propose **Depuis le début**. |
| **Garder un historique de ce que j'écoute** | Décoché, plus rien n'est ajouté à l'Historique. |
| **Au lancement de TuneMender** | Choisissez la fenêtre principale ou le mini lecteur pour le prochain lancement. |
| **Garder le mini lecteur au-dessus des autres fenêtres** | Le mini lecteur reste au-dessus des autres applications. |

## Touches

| Touche | Action |
|---|---|
| **Espace** | Pause ou reprise |
| **←** / **→** | Reculer ou avancer dans le morceau |
| **⌘←** / **⌘→** | Morceau précédent ou suivant |
| **L** | Replier ou rouvrir la file |
| **V** | Grand lecteur |
| **F** | Visualisation en plein écran |
| **⇧P** | Nouvelle fenêtre de visualisation |
| **⇧F** | Fermer les fenêtres de visualisation, ou les rouvrir |
| **M** | Mixage |
| **⌘Z** / **⇧⌘Z** | Annuler, rétablir |
