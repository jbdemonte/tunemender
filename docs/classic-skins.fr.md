# Habillages Classic

Le mini lecteur peut porter un **habillage Classic** : un fichier `.wsz`, ces habillages faits pour les lecteurs personnalisables de la fin des années 1990. Ce sont les habillages de Winamp 2 et du mode Classic de Winamp 5 ; TuneMender les lit avec son propre code, n'exécute rien de ce qu'ils contiennent et n'a aucun lien avec les éditeurs de ces lecteurs.

Un habillage change l'apparence du mini lecteur, jamais ce qu'il fait : la musique, la file, l'égaliseur et les réglages sont ceux de TuneMender, les mêmes que dans la fenêtre. La cabine de mixage garde ses propres skins.

## En trouver un et l'utiliser

Des collections publiques en rassemblent des dizaines de milliers, par exemple [le Winamp Skin Museum](https://skins.webamp.org/). Un habillage appartient à son auteur : être en ligne ne le rend pas libre d'être partagé à nouveau.

- **Réglages › Visualisations › Habillages du lecteur Classic** : **Importer un habillage Classic…** prend un `.wsz`, un `.zip`, ou un dossier qui contient les images d'un habillage. On peut aussi déposer un fichier ou un dossier sur la liste, et un `.wsz` ouvert depuis le Finder y arrive.
- Après un import, le **rapport** de l'habillage dit ce qui a été trouvé. **Utiliser cet habillage** le met ; **Pas maintenant** garde l'habillage en cours.
- **TuneMender Classic (intégré)** est un habillage propre à TuneMender, toujours présent.
- **Lecteur TuneMender** remet le mini lecteur habituel. Le même choix est dans le menu d'options de la fenêtre Classic : **Utiliser le lecteur TuneMender**.
- Les habillages importés sont copiés, inchangés, dans le dossier `ClassicSkins` du dossier de support de TuneMender. **Retirer** supprime cette copie et ôte l'habillage de la liste ; le fichier importé reste où il était.

## Les trois fenêtres

La playlist et l'égaliseur se fixent à chacun des quatre côtés du mini lecteur ou de l'autre module accroché. Faites glisser leur barre de titre pour les déplacer. **Fenêtre › Remettre le mini lecteur en place** rattache les modules libres et conserve les ancrages existants.

Le menu d'options propose **Garder au-dessus des autres fenêtres** et **Habillage**. Vous pouvez aussi déposer un fichier `.wsz` sur le mini lecteur. Pour ouvrir directement le mini lecteur, choisissez-le dans **Réglages › Général**. Quand il est seul, la croix le range sans interrompre la musique. L'icône du Dock rappelle la fenêtre principale.

- **Fenêtre principale** : précédent, lecture, pause, stop (pause et retour au début du morceau ; la file reste), suivant, éjecter (ouvre des fichiers). La longue barre se déplace dans le morceau, les petites règlent le volume et la balance. **Aléatoire** et **Répéter** sont ceux du lecteur ; Répéter passe de désactivé à tout, et *répéter un morceau* est dans le menu d'options. **EQ** et **PL** affichent ou masquent l'égaliseur et la playlist. Un clic sur le temps affiche le temps restant. Un clic sur le petit visualiseur passe du spectre à la forme d'onde, puis à rien ; il ne bouge que pendant la lecture et quand la fenêtre est visible.
- **Menu d'options** (le petit bouton en haut à gauche, ou un clic droit) : répétition, temps restant, visualisation, **Taille** (0,5× à 4× par demi-pas : chaque pixel de l'habillage devient un carré d'un demi-point à 4 points), le rapport, le lecteur TuneMender, les réglages.
- **Égaliseur** : ses dix curseurs et son préampli déplacent l'égaliseur de TuneMender, bandes de 31 Hz à 16 kHz. Les anciens habillages impriment 60 Hz … 16 kHz sous les curseurs : ce qu'on entend, ce sont les dix bandes de TuneMender. **ON** allume ou éteint l'égaliseur ; **PRESETS** ouvre les préréglages, les vôtres, une remise à zéro et **Garder ce réglage pour cet album**. **AUTO** bascule le réglage propre à l'album : allumé, le réglage entendu est gardé pour l'album en cours, comme avec **Garder ce réglage pour cet album** ; un second clic l'oublie, et l'album est de nouveau entendu avec le réglage général. Il reste allumé tant que l'album a un réglage à lui ; sans album en cours, il ne fait rien.
- **Playlist** : un double clic lit un morceau ; un clic, ⇧ et ⌘ sélectionnent ; les boutons du bas ouvrent les menus **Ajouter**, **Retirer**, **Sélectionner**, **Divers** et **Liste**. Son coin en bas à droite la redimensionne par pas de l'habillage.
- Un double clic sur une barre de titre, ou son petit bouton, replie une fenêtre en bandeau ; une seconde fois la déplie.
- Un habillage peut donner à ses fenêtres une forme propre (le fichier `REGION.TXT`) : hors de cette forme, la fenêtre est transparente. Sa barre de titre la déplace toujours.

**Touches** : **L** affiche ou masque la playlist, **E** l'égaliseur, comme dans le mini lecteur habituel. Avec **Afficher le focus clavier dans les fenêtres Classic** (dans les mêmes réglages), **Tab** passe d'un bouton à l'autre d'une fenêtre Classic qui a le clavier, **Espace** appuie, les flèches déplacent un curseur. VoiceOver lit chaque bouton et chaque curseur des trois fenêtres.

Le titre de la fenêtre principale est écrit avec les lettres de l'habillage. Elles ne connaissent que l'alphabet latin : les accents tombent (É s'affiche E), et un titre dans une autre écriture est écrit dans la police du Mac. **Titres dans la police du système** utilise toujours la police du Mac.

## Le rapport

**Rapport…** dans les réglages, ou **Rapport sur l'habillage…** dans le menu d'options, liste chaque fichier de l'habillage et ce qu'il en est advenu :

- **Compatible** : toutes les images qu'utilise TuneMender sont là.
- **Compatible, avec des images de remplacement pour celles qui manquent** : des images manquent ou sont illisibles ; l'habillage intégré de TuneMender prête les siennes. La fenêtre fonctionne de la même façon.
- **Partiel** : l'image de la fenêtre principale manque.

Les fichiers qu'un habillage peut contenir et que TuneMender n'utilise pas sont nommés comme tels : curseurs (`.cur`), images des fenêtres de médiathèque, de vidéo et de studio de visualisation (`MB.BMP`, `VIDEO.BMP`, `AVS.BMP`), fenêtres génériques (`GEN.BMP`), polices, fichiers « lisez-moi ». **Copier le rapport** le met dans le presse-papiers ; **Enregistrer en JSON…** l'écrit dans un fichier, sans aucun chemin ni aucune musique à vous.

Un habillage Modern (`.wal`) est refusé : TuneMender ne lit que les habillages Classic.

## Sécurité

Un habillage est lu, jamais exécuté : TuneMender prend ses images (BMP) et trois fichiers texte (`PLEDIT.TXT` pour les couleurs de la playlist, `VISCOLOR.TXT` pour celles du visualiseur, `REGION.TXT` pour les formes), et laisse le reste. Une archive est vérifiée avant tout décodage : au plus 32 Mo, 512 fichiers, 128 Mo une fois décompressée, 16 Mo par fichier, des images d'au plus 4096 × 4096 ; les liens, les entrées chiffrées et les chemins qui sortent de l'archive sont refusés, et une archive dans l'archive n'est jamais ouverte. Un habillage qui enfreint ces règles est refusé en entier, et l'habillage en cours reste.

## En faire un

**Enregistrer le kit d'auteur…** dans les réglages écrit un dossier, **TuneMender Classic kit**, dans le dossier choisi, avec :

- `templates/` : un BMP par image d'habillage, à sa taille, chaque partie d'une couleur à elle ;
- `COORDINATES.md` : le rectangle de chaque partie de chaque image, et le format des fichiers texte (en anglais) ;
- `webamp-LICENSE.txt` : la licence du projet webamp, d'où viennent ces coordonnées : gardez-la avec elles si vous les transmettez ;
- `TuneMender Classic.wsz` : l'habillage intégré, à modifier à volonté.

Peignez par-dessus les gabarits, gardez les noms de fichiers, mettez-les dans un ZIP dont l'extension est `.wsz`, et importez-le. Les coordonnées viennent du projet [webamp](https://github.com/captbaritone/webamp) (licence MIT).

## Images HD

Un habillage Classic est dessiné à un pixel par pixel de l'habillage : aux grandes tailles et sur un écran Retina, chacun de ses pixels devient un carré visible. Un habillage peut aussi porter des **images HD** : les mêmes images, **redessinées** avec plus de pixels, que TuneMender utilise quand la taille et l'écran demandent plus de détail que les BMP n'en contiennent. Une copie agrandie d'un BMP n'apporte rien : seules des images redessinées rendent un habillage plus net. **Images HD**, dans les réglages, active ou coupe leur usage.

Un habillage avec images HD reste un habillage Classic ordinaire : ses BMP sont tous là, et les lecteurs qui ignorent les images HD le lisent comme avant.

### Le fichier de description

À côté de `MAIN.BMP` (dans le même dossier de l'archive), un fichier nommé `TUNEMENDER-HD.JSON` liste les images HD. Deux versions sont lues.

Version 1, une densité pour toutes les images :

```json
{ "version": 1, "resource_scale": 4,
  "assets": { "main.bmp": { "path": "hd/4x/main.png", "logical_size": [275, 116] } } }
```

Version 2, une ou plusieurs densités par image, et des informations facultatives :

```json
{ "version": 2,
  "metadata": { "name": "Example HD", "author": "Artist", "license": "See credits", "description": "…" },
  "assets": { "main.bmp": { "logical_size": [275, 116],
      "variants": { "2": { "path": "hd/2x/main.png", "quality": "redrawn" },
                    "4": { "path": "hd/4x/main.png" } } } } }
```

- Les clés de `assets` sont les noms des BMP de l'habillage (`main.bmp`, `cbuttons.bmp`, `eqmain.bmp`, `pledit.bmp`…), en majuscules ou en minuscules. `logical_size` est la taille de ce BMP, en ses pixels.
- Les densités sont 2, 4 et 8. `quality` est facultatif : `redrawn` (redessinée), `upscaled` (agrandie), `mixed` (en partie redessinée) ou `unknown`.
- Les nombres sont des entiers écrits sans décimale ni exposant : `4`, pas `4.0` ni `4e0`.
- Le fichier fait au plus 256 Ko.

### Où vont les fichiers, et leurs tailles

- Chaque chemin commence par `hd/`, est écrit en ASCII imprimable sans `:` ni `\`, compte au plus 255 caractères, a au plus quatre parties (`hd/a/b/fichier.png`), dont aucune n'est vide, `.` ou `..`, et finit par `.png`. Par exemple `hd/2x/main.png` et `hd/4x/main.png`.
- Une image de densité d mesure exactement la taille du BMP fois d : `MAIN.BMP` fait 275 × 116, son image 2× fait donc 550 × 232 et son image 4× 1100 × 464.
- Les fichiers de `hd/` ne remplacent jamais un BMP : un habillage qui porte le fichier de description réserve son dossier `hd` à ses images HD.
- Une image de la description peut manquer : quand la description donne la même image à une autre densité, celle-ci est essayée ; quand aucune ne peut être lue, le BMP est dessiné à sa place. Le rapport le dit.

### Sortes de PNG

Acceptés : les PNG fixes, en gris, RVB, palette, gris avec alpha et RVBA, aux profondeurs que PNG permet. Refusés : les PNG entrelacés et animés, les fichiers qui ont une partie obligatoire inconnue, et ceux qui dépassent les limites de l'habillage (au plus 4096 × 4096 pixels). Les profils de couleur et le gamma sont ignorés : les images sont lues comme du sRGB.

La transparence n'ouvre jamais une fenêtre : là où le BMP est opaque, la fenêtre reste opaque. Seul `REGION.TXT` donne sa forme à une fenêtre, comme pour tout habillage Classic.

### Ce qui est dessiné

Trois densités comptent ; la note sous **Images HD**, dans les réglages, donne celle qui est dessinée, et le rapport de l'habillage en usage celle que chaque image a utilisée :

- **demandée** : les pixels d'écran par pixel de l'habillage, selon la taille et l'écran (2× sur un écran Retina donne 4) ;
- **dessinée** : la densité à laquelle les fenêtres sont dessinées, 8 au plus ;
- **utilisée**, pour chaque image : la densité de l'image HD d'où elle vient.

Quand la taille et l'écran ne demandent pas plus d'un pixel par pixel de l'habillage, les BMP sont dessinés. Sinon les fenêtres sont dessinées à la densité demandée, arrondie au-dessus. Quand la plus grande densité de l'habillage est plus faible et la divise, elles sont dessinées à cette densité et l'écran les agrandit exactement. Chaque image prend la plus petite de ses images HD assez dense, sinon la plus grande qu'elle a ; une image faite à une autre densité est réduite ou agrandie à celle qui est dessinée. Quand les images prendraient trop de mémoire (192 Mio en tout pour les images préparées et ce que les fenêtres en montrent — une limite des images HD, pas de l'app), la densité dessinée baisse, et les réglages le disent. La lecture d'une image peut prendre jusqu'à 128 Mio de plus pendant la préparation des fenêtres : une image qui en demande davantage est écartée (« trop volumineux pour être préparé »). Une playlist dont la taille en pixels de l'habillage multipliée par le carré de la densité dépasse 4 194 304 pixels est dessinée à 1× plutôt qu'à une forte densité.

### Le rapport

Le rapport de l'habillage a une ligne pour le fichier de description, puis une par image HD : fournie, avec sa densité, ou illisible avec la raison (absente, de mauvaise taille, sorte de PNG refusée…). Une image indiquée comme fournie a eu son en-tête PNG lu : elle peut encore échouer quand elle est lue en entier, pendant la préparation des fenêtres. Sous **En usage**, le rapport de l'habillage en usage dit d'où chaque image a été dessinée, et ces échecs.

Les images vectorielles (SVG) ne sont pas encore lues : une entrée `vectors` est signalée et mise de côté.

## Limites

- Habillages Classic seulement : pas d'habillages Modern, pas de plugins, pas de fenêtres de studio de visualisation, de vidéo ou de médiathèque.
- Les curseurs et les polices de l'habillage ne sont pas utilisés ; la playlist est écrite dans la police du Mac, aux couleurs de l'habillage.
- Le visualiseur d'une fenêtre Classic est le petit visualiseur de l'habillage. Les visualisations de TuneMender restent dans le grand lecteur et dans leurs fenêtres.
