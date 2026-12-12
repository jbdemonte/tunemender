# Habillages Classic

Le lecteur détaché peut porter un **habillage Classic** : un fichier `.wsz`, ces habillages faits pour les lecteurs personnalisables de la fin des années 1990. Ce sont les habillages de Winamp 2 et du mode Classic de Winamp 5 ; TuneMender les lit avec son propre code, n'exécute rien de ce qu'ils contiennent et n'a aucun lien avec les éditeurs de ces lecteurs.

Un habillage change l'apparence du lecteur détaché, jamais ce qu'il fait : la musique, la file, l'égaliseur et les réglages sont ceux de TuneMender, les mêmes que dans la fenêtre. La cabine de mixage garde ses propres skins.

## En trouver un et l'utiliser

Des collections publiques en rassemblent des dizaines de milliers, par exemple [le Winamp Skin Museum](https://skins.webamp.org/). Un habillage appartient à son auteur : être en ligne ne le rend pas libre d'être partagé à nouveau.

- **Réglages › Visualisations › Habillages du lecteur Classic** : **Importer un habillage Classic…** prend un `.wsz`, un `.zip`, ou un dossier qui contient les images d'un habillage. On peut aussi déposer un fichier ou un dossier sur la liste, et un `.wsz` ouvert depuis le Finder y arrive.
- Après un import, le **rapport** de l'habillage dit ce qui a été trouvé. **Utiliser cet habillage** le met ; **Pas maintenant** garde l'habillage en cours.
- **TuneMender Classic (intégré)** est un habillage propre à TuneMender, toujours présent.
- **Lecteur TuneMender** remet le lecteur détaché habituel. Le même choix est dans le menu d'options de la fenêtre Classic : **Utiliser le lecteur TuneMender**.
- Les habillages importés sont copiés, inchangés, dans le dossier `ClassicSkins` du dossier de support de TuneMender. **Retirer** supprime cette copie et ôte l'habillage de la liste ; le fichier importé reste où il était.

## Les trois fenêtres

L'habillage habille les trois modules du lecteur détaché : la **fenêtre principale**, l'**égaliseur** et la **playlist** (la file). Ils restent collés et se déplacent ensemble comme les modules habituels ; **Fenêtre › Remettre le lecteur détaché en place** les ramène côte à côte sur l'écran.

- **Fenêtre principale** : précédent, lecture, pause, stop (pause et retour au début du morceau ; la file reste), suivant, éjecter (ouvre des fichiers). La longue barre se déplace dans le morceau, les petites règlent le volume et la balance. **Aléatoire** et **Répéter** sont ceux du lecteur ; Répéter passe de désactivé à tout, et *répéter un morceau* est dans le menu d'options. **EQ** et **PL** affichent ou masquent l'égaliseur et la playlist. Un clic sur le temps affiche le temps restant. Un clic sur le petit visualiseur passe du spectre à la forme d'onde, puis à rien ; il ne bouge que pendant la lecture et quand la fenêtre est visible.
- **Menu d'options** (le petit bouton en haut à gauche, ou un clic droit) : répétition, temps restant, visualisation, **Taille** (1× à 4× : chaque pixel de l'habillage devient un carré de 1 à 4 points), le rapport, le lecteur TuneMender, les réglages.
- **Égaliseur** : ses dix curseurs et son préampli déplacent l'égaliseur de TuneMender, bandes de 31 Hz à 16 kHz. Les anciens habillages impriment 60 Hz … 16 kHz sous les curseurs : ce qu'on entend, ce sont les dix bandes de TuneMender. **ON** allume ou éteint l'égaliseur ; **PRESETS** ouvre les préréglages, les vôtres, une remise à zéro et **Garder ce réglage pour cet album**. **AUTO** ne fait rien dans TuneMender.
- **Playlist** : un double clic lit un morceau ; un clic, ⇧ et ⌘ sélectionnent ; les boutons du bas ouvrent les menus **Ajouter**, **Retirer**, **Sélectionner**, **Divers** et **Liste**. Son coin en bas à droite la redimensionne par pas de l'habillage.
- Un double clic sur une barre de titre, ou son petit bouton, replie une fenêtre en bandeau ; une seconde fois la déplie.
- Un habillage peut donner à ses fenêtres une forme propre (le fichier `REGION.TXT`) : hors de cette forme, la fenêtre est transparente. Sa barre de titre la déplace toujours.

**Touches** : **L** affiche ou masque la playlist, **E** l'égaliseur, comme dans le lecteur détaché habituel. Avec **Afficher le focus clavier dans les fenêtres Classic** (dans les mêmes réglages), **Tab** passe d'un bouton à l'autre d'une fenêtre Classic qui a le clavier, **Espace** appuie, les flèches déplacent un curseur. VoiceOver lit chaque bouton et chaque curseur des trois fenêtres.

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
- `TuneMender Classic.wsz` : l'habillage intégré, à modifier à volonté.

Peignez par-dessus les gabarits, gardez les noms de fichiers, mettez-les dans un ZIP dont l'extension est `.wsz`, et importez-le. Les coordonnées viennent du projet [webamp](https://github.com/captbaritone/webamp) (licence MIT).

## Limites

- Habillages Classic seulement : pas d'habillages Modern, pas de plugins, pas de fenêtres de studio de visualisation, de vidéo ou de médiathèque.
- Les curseurs et les polices de l'habillage ne sont pas utilisés ; la playlist est écrite dans la police du Mac, aux couleurs de l'habillage.
- Le visualiseur d'une fenêtre Classic est le petit visualiseur de l'habillage. Les visualisations de TuneMender restent dans le grand lecteur et dans leurs fenêtres.
