# La cabine de mixage

*[In English](mixing.md)*

**Mixage**, dans la colonne de gauche (ou la touche `M`), ouvre deux platines et une table sur
toute la fenêtre. La quitter (`Échap`) la laisse jouer : une barre en bas de la fenêtre y ramène.
Le lecteur et la cabine ne sonnent jamais ensemble : lancer l'un arrête l'autre. La cabine ne
fait que lire votre musique ; elle n'écrit rien dans la collection.

Chaque commande s'explique toute seule : laissez le pointeur dessus une demi-seconde. Ces bulles
se coupent dans les réglages de la cabine ; elles reviennent tant que la touche Option est tenue.

## Enchaîner deux morceaux, en trente secondes

1. En bas, dans **Musique**, trouvez un morceau et cliquez sur **A** à côté de lui (ou
   glissez-le sur la platine de gauche). Appuyez sur **Lecture**.
2. Trouvez le morceau suivant et cliquez sur **B**.
3. La platine B dit qu'elle est prête : cliquez dessus sur **Enchaîner vers B** (le même bouton
   se trouve sur la ligne entre les platines et la musique). La platine B entre, le curseur de
   fondu traverse tout seul, et la platine A s'arrête. Appuyer sur Lecture de B la lance
   par-dessus A : les deux jouent, et le curseur de fondu choisit laquelle on entend.

C'est tout. Le bandeau entre les platines et la musique dit toujours ce qui va se passer : quel
morceau vient ensuite, comment (en rythme quand les deux tempos sont proches, en simple fondu
sinon) et en combien de temps.

## Simple ou Avancé

En haut à gauche. **Simple** montre ce qu'il faut pour passer d'un morceau au suivant : le
disque, Cue, Lecture, Sync, le tempo, les volumes, les basses, médiums et aigus, le curseur de
fondu. **Avancé** ajoute le gain, le filtre, les repères, les boucles, le verrou de ton, Frein et
Spin, et les réglages du casque.

Passer de l'un à l'autre ne change jamais le son. Un réglage qui n'est pas au repos s'affiche en
pastille sous le titre de la platine, même quand sa commande est masquée : un clic le remet au
repos, **Remettre à plat** les remet tous, en douceur.

## Trouver la musique

Sous les platines, **Musique** est un tableau : pochette, titre, artiste, album, une note et sa
couleur, BPM, tonalité, durée, et où en est le morceau (sur une platine, dans une liste, déjà
joué). À gauche, où chercher : toute la collection, un album, un artiste, un genre, une playlist,
ou ce qui a **déjà été joué**.

- Tapez quelques lettres dans la recherche (`⌘F`).
- Cliquez sur le nom d'une colonne pour trier.
- **A** ou **B**, au survol d'une ligne, pose le morceau sur la platine. Un double clic le pose
  sur la platine qui ne joue pas. On peut aussi le glisser sur une platine ou sur une liste.
  Un clic avec `⌘` ou `⇧` prend plusieurs lignes : glissées, elles partent ensemble.
- Au clavier : `↑` `↓` parcourent, `⇧←` et `⇧→` posent sur A ou B, `↩` ajoute à la suite.
- Un clic droit sur une ligne écrit une **note** (80 lettres) et une **couleur** pour le morceau.
  Elles restent dans la cabine, dans son propre dossier, et ne sont jamais écrites dans la musique.
- **Analyser tempos et tonalités** lit les morceaux affichés (500 au plus) pour remplir les
  colonnes BPM et Tonalité à l'avance. Sans cela, un tempo et une tonalité sont trouvés quand le
  morceau arrive sur une platine.
- Cliquez sur la colonne **Tonalité** pour trier selon la roue Camelot. La pastille est pleine
  quand le morceau se marie avec la tonalité de la platine que la salle entend, et en contour
  sinon.
- Le filtre à côté de la recherche garde les morceaux à **±6 % du tempo de la platine A ou B**,
  dans des **tonalités compatibles**, ou les deux. Les deux ensemble font **Goes well next** :
  tonalités compatibles d'abord, puis l'écart de tempo le plus petit, les morceaux déjà joués
  estompés.

Une platine que la salle entend est protégée : pour remplacer son morceau, tenez Option.

De chaque côté, **À suivre sur A** et **À suivre sur B** sont les files des platines : on y
dépose des morceaux, on les réordonne en glissant, on les replie pour laisser la place au
tableau. La flèche en tête de liste dit si le morceau suivant part tout seul.

Les platines lisent tout ce que lit le lecteur : MP3, M4A, FLAC, WAV, AIFF, CAF et M4B, et, par
le ffmpeg que TuneMender utilise, Ogg, Opus, WMA, Monkey's Audio, WavPack, les musiques de
consoles et les modules de trackers. Sans ffmpeg, ces fichiers restent grisés, avec la raison
sous le pointeur.

## Passer d'un morceau au suivant

Le bandeau a trois commandes :

- **Mixer maintenant** (« Enchaîner vers B » dès que la cabine sait où elle va) : l'enchaînement part tout de suite.
- **À la fin du morceau** : un seul enchaînement, quand le morceau arrive vers sa fin.
- **Mix auto** : la cabine joue toute seule, d'une platine à l'autre, en prenant la suite dans
  les listes.

Si les deux tempos sont connus et à moins de 8 % l'un de l'autre, le morceau entrant prend le
tempo de l'autre et entre sur le temps. Sinon, les deux se croisent en simple fondu : jamais de
silence entre les deux. **Annuler** abandonne une demande, ou revient en une seconde au morceau
qui partait. Prendre le curseur de fondu pendant un enchaînement vous rend la main, sans
à-coup. La durée d'un enchaînement se règle dans les réglages de la cabine.

Trente secondes avant la fin d'un morceau que la salle entend, son temps passe au rouge et la
cabine prévient si rien n'est prêt pour la suite.

## Une platine

- **Lecture**, et **Cue** : à l'arrêt, Cue pose le point de départ là où est le morceau, ou joue
  depuis ce point tant qu'on le tient ; en lecture, il y revient et s'arrête.
- **Le disque** tourne avec la musique. Faites-le tourner à la souris, ou glissez deux doigts
  dessus au trackpad, pour scratcher.
- **Tempo** : la tirette, vers le bas c'est plus vite. **+** et **−** (Avancé) poussent ou
  retiennent le morceau tant qu'on appuie.
- **Tap** (Avancé) lit un tempo sur les tapes : quatre suffisent, les huit dernières sont
  moyennées, et **Garder** donne au morceau le tempo trouvé, sur le temps où tombe déjà son
  premier temps.
- **Le tempo d'un morceau** est trouvé à son premier chargement, puis gardé, avec son point Cue,
  ses repères et sa tonalité. S'il est lu deux fois trop vite ou trop lent, ou si les temps
  tombent à côté du pied, clic droit sur le tempo : la correction est gardée elle aussi. Le même
  menu décale la grille de 10 ms par clic, ou de 1 ms avec Maj.
- **Sync** prend le tempo de l'autre platine. Le bouton dit où on en est : « Même tempo » quand
  les vitesses sont égales, « Calé » quand les temps tombent aussi ensemble. Tant qu'il est
  allumé, la platine est gardée sur le temps de l'autre : elle joue un rien plus vite ou plus
  lentement, jamais plus de 1,5 %, et jamais pendant que votre main est sur le disque. Si les
  deux s'écartent trop, le bouton dit « Recaler », et un appui les ramène. Il suit le tempo que
  l'app a trouvé : quand ce tempo est faux, le résultat l'est aussi, et « Suivre le temps »
  s'éteint dans les réglages de la cabine.
- Sous le titre, des pastilles disent ce que fait la platine : en lecture, **dans la salle**
  (déduit des réglages : elle joue, et son volume et le curseur la laissent passer), à suivre. Avec un casque
  configuré, les boutons **Salle** et **Casque** sont sur la même ligne et montrent où va la platine.
- En Avancé : **Repères 1 à 8** en deux rangées de quatre, la **Boucle** automatique avec sa
  rangée de longueurs de 1/8 à 32 temps et la flèche qui ramène la dernière boucle, les boucles
  manuelles **Entrée**, **Sortie**, **Sortir / Relancer**, les sauts de temps, **Slip**, les
  loop rolls tenus, **Verrou de ton** (les notes gardent leur hauteur quand le tempo change), le
  **décalage de tonalité** de ±6 demi-tons avec **Accorder la tonalité**, lecture à l'envers,
  **Frein** et **Spin**.
- Un clic droit sur un repère le **nomme** (24 lettres) ou le **retire**. Le point Cue, les
  repères, la dernière boucle et la tonalité restent avec le morceau d'une séance à l'autre.

Les deux bandes du haut montrent les deux morceaux qui défilent sous un trait fixe, graves,
médiums et aigus chacun dans sa couleur, avec les temps et le numéro de chaque mesure : alignez
les temps de l'un sur ceux de l'autre. Les loupes montrent de 4 à 16 secondes.

## Repères, boucles et sauts

**Quantiser** (Avancé, allumé par défaut) fait tomber les repères, les boucles et les sauts de
temps sur le temps le plus proche quand le tempo du morceau est connu. Un seul interrupteur
pour toute la cabine.

Une boucle se fait à la main : **Entrée** pose son début, **Sortie** sa fin et la lance.
**Sortir / Relancer** la laisse aller là où est le morceau, ou, sans boucle en cours, ramène la
dernière boucle manuelle. La boucle automatique dure autant de temps que la taille allumée dans
sa rangée, d'un huitième à trente-deux.

**◀** et **▶** sautent de 1, 2, 4, 8, 16 ou 32 temps, choisis dans le menu entre les deux ; un
saut tombe toujours sur la grille, et dans une boucle il déplace la boucle avec lui.

**Slip** laisse le morceau avancer en silence pendant qu'une boucle, un scratch, la marche
arrière ou un frein tient le son : au relâchement, il est là où il aurait joué. Tenu à l'envers
avec Slip, c'est un censor. Les quatre boutons **Roll** bouclent un quart, un demi, un ou deux
temps tant qu'on les tient, avec Slip d'office.

## Les tonalités

Une tonalité s'écrit sur la **roue Camelot** (`8A`, `8B`…) par défaut, en notes (`Am`, `C`) ou
les deux, au choix dans les réglages de la cabine. Deux tonalités se marient quand c'est la même,
des voisines sur la roue dans le même mode, ou le même numéro dans l'autre mode. La pastille de
tonalité d'une platine et du tableau suit cette règle : pleine quand les deux se marient, en
contour sinon.

Le **décalage de tonalité** monte ou descend les notes d'une platine de six demi-tons au plus
sans changer son tempo, par les mêmes grains que le Verrou de ton ; le bouger allume le Verrou de
ton. **Accorder la tonalité** prend le plus petit décalage de deux demi-tons au plus qui fait se
marier la platine avec l'autre, et ne fait rien s'il n'y en a pas. La compatibilité affichée tient
aussi compte du décalage de l'autre platine et, Verrou de ton éteint, de son tempo : un morceau
joué 6 % plus vite monte d'un demi-ton.

## La table

Par platine : aigus, médiums et basses (chacun coupe complètement), la tirette de volume et son
niveau ; en Avancé, le gain et un filtre (à gauche les aigus s'en vont, à droite les graves). Au
milieu, le niveau de la salle en décibels, avec une lampe rouge quand c'est trop fort, et son
volume. En bas, le curseur de fondu.

Tant qu'on tient une commande, sa valeur s'affiche. Un double clic la remet au repos ; Maj la
rend dix fois plus fine. Rien ne bouge par accident : un clic simple sur un bouton ne change
rien, un clic à côté d'une tirette ne la fait pas sauter, et la molette de la souris n'agit
qu'après un instant de repos sur la commande.

## Les niveaux

La cabine égalise le niveau des morceaux. La correction d'un morceau est lue dans ses
étiquettes quand il en porte une (ReplayGain, R128, le contrôle de volume d'iTunes) ; sans
étiquette, le niveau est mesuré sur le son lu pour la cabine : un RMS à portes sur des blocs de
400 ms, visant −14 LUFS, ce qui est une approximation et est documenté comme tel. La correction
est gardée avec la fiche du morceau, dans ±12 dB, et s'affiche sous le bouton **Gain**. Ce
bouton reste le vôtre : au milieu, il n'ajoute rien. Les vu-mètres d'une platine montrent le
niveau après les deux. Le réglage **Égaliser le niveau des morceaux** coupe tout cela, et il est
allumé par défaut.

## Le casque

Pour entendre un morceau avant la salle, le Mac a besoin d'**une seconde sortie son** : un écran
qui a du son, une carte son USB, un casque USB. (Ses haut-parleurs et sa prise casque sont une
seule et même sortie.) Choisissez la salle et le casque dans les réglages de la cabine. Le bouton
casque d'une platine l'envoie au casque, et le bouton **Salle** à côté, sous le titre de la platine, la laisse entrer dans
la salle : les deux, l'un ou l'autre, ou aucun. Éteignez le haut-parleur pour écouter un morceau
au casque seul ; **Enchaîner vers** cette platine le rallume. **Cue/Mix** (Avancé) va de ce
qui est préécouté à ce que la salle entend. Les sorties sans fil jouent en retard : trop pour
caler à l'oreille.

Avec une seule sortie, **Split cue** (éteint par défaut) envoie la salle en mono à gauche et la
pré-écoute en mono à droite : un câble en Y fait le reste. Il est ignoré dès qu'une seconde
sortie est choisie.

## Effets et micro

Deux effets, chacun sur la platine A, la platine B, le micro ou tout le mix : écho, réverbération,
flanger, phaser, balayage, crusher, roll et gate, réglés en temps du morceau. Le delay ping-pong
renvoie ses répétitions d'un côté à l'autre, la réverbération figée tient sa queue tant qu'elle est
allumée, et le transform hache le son en mesure, d'une noire à une double croche. Un effet en
marche s'affiche en haut de la cabine, même quand son onglet est fermé.

Le micro a son niveau, ses graves, ses aigus, un coupe-bas, et le **Talkover** : de combien la
musique s'efface quand quelqu'un parle. macOS demande la première fois si TuneMender peut
écouter ; il n'écoute que pendant que le micro est ouvert, ce que la cabine rappelle en haut.

## Les pads

L'onglet **Pads** contient huit grands pads. Déposez un son sur l'un d'eux depuis le Finder ou la
table de musique : une copie est gardée dans le dossier de la cabine, jamais lue depuis la
collection pendant la soirée, et les trente premières secondes sont utilisées. Un clic droit sur un
pad donne son nom, son mode (One shot, Tant que tenu ou Boucle), son niveau, ou permet de le vider.
Les pads sortent dans la salle, après le crossfader et avant le limiteur, et sont enregistrés.
Chaque pad a une touche : aucune n'est posée avant d'en choisir une dans le panneau des touches.

## Les écrans

L'onglet **Écrans** montre chaque panneau, en direct et en petit. Ouvrez-en un sur n'importe quel
écran, en fenêtre ou en plein écran, choisissez sa visualisation, laissez-le en changer tout seul,
passez-le au noir et ramenez-le. Rien ne s'affiche sur un écran projeté que sa visualisation.

## Déjà joué

**Déjà joué** est gardé soirée après soirée dans le dossier de la cabine : une soirée dure
jusqu'à plus de deux heures sans morceau dans la salle, et les soixante dernières sont gardées.
Chaque passage dit quand il est entré dans la salle, combien de temps il y a été entendu, et sur
quelle platine.

Choisissez une soirée en tête de liste. **Enregistrer comme playlist** en fait une playlist de
TuneMender, dans l'ordre des morceaux. **Exporter la liste des morceaux…** écrit un fichier
texte, une ligne `HH:MM  Artiste — Titre` par passage, et une feuille `.cue` à côté quand la
soirée a été enregistrée, chaque morceau compté depuis le début de l'enregistrement.

## Enregistrer

**Rec** enregistre le mix de la salle, voix comprise, avant application de l'égaliseur, de la
balance et du volume du lecteur. Choisissez M4A, WAV ou FLAC selon les formats pris en charge
par macOS. À l'arrêt, un fichier texte et une feuille cue apparaissent à côté de l'enregistrement.
Tous deux indiquent à quel instant chaque morceau est entré dans le mix. Vous pouvez les
désactiver dans les réglages.

## Les réglages de la cabine

Le bouton à curseurs, en haut à droite, range ce qu'on règle une fois :

- **Son** : la sortie de la salle, celle du casque, le split cue sur une sortie, le micro, le
  niveau des morceaux égalisé, et la liste des morceaux écrite à côté d'un enregistrement.
  Laissez **Salle** sur le choix par défaut pour reprendre la sortie, l'égaliseur général, la balance
  et le volume du lecteur. Les réglages propres à un album restent réservés au lecteur. Si vous
  coupez le son du lecteur, la salle devient muette même si les vumètres affichent le niveau du mix.
  Choisir explicitement une sortie ou partager une sortie unique avec la préécoute conserve le mix
  d'origine. Les réglages du lecteur ne modifient jamais la préécoute.
- **Platines** : vinyle ou lecteur CD pour chacune (un vinyle met un instant à partir et à
  s'arrêter ; le bord d'une molette de CD pousse ou retient, son dessus scratche), la plage du
  tempo (±6 à ±50 %), le curseur de fondu en fondu ou en coupe, et Quantiser.
- **Mix auto** : la durée d'un enchaînement, en temps.
- **Aspect** : l'habillage, l'écriture des tonalités (Camelot, notes ou les deux), les bulles
  d'aide. La taille de la cabine n'est pas un réglage : faites glisser la poignée entre la cabine
  et la musique en dessous, et les platines, la table de mixage et les formes d'onde grandissent ou
  rétrécissent ensemble ; un double-clic dessus revient à la taille habituelle.
- **Contrôleur** : les contrôleurs vus, « Utiliser ce contrôleur », « Apprendre… » et « Oublier
  toutes les liaisons ».

## Les touches

Le bouton clavier, en haut, les montre avec les lettres de votre clavier. Par défaut, sur un
clavier français, `& A Z E` sont cue, lecture,
sync et boucle de la platine A, `Q S` la retiennent et la poussent ; `! I O P` et `K L` font de
même pour la platine B ; les flèches gauche et droite déplacent le curseur de fondu ; la touche
à droite du `N` lance « Mixer maintenant ».

Pour changer un raccourci, ouvrez cette fiche, cliquez sur la pastille de l'action et appuyez
sur la touche voulue. Échap annule la saisie. Si la touche appartient déjà à une autre action,
les deux échangent leurs touches. Par exemple, donner `Q` à « Lecture ou pause » sur la platine A
donne `A` à « Retenir » sur cette platine. Vos choix sont conservés à la fermeture de l'app.
La flèche à côté d'une pastille rétablit sa touche d'origine. « Tout remettre d'origine »
rétablit tous les raccourcis.

## Un contrôleur

Un contrôleur MIDI branché sur un port USB peut commander la cabine. La première ouverture de la
cabine ouvre l'écoute ; les contrôleurs vus sont listés dans les réglages de la cabine, sous
**Contrôleur**, avec « connecté » ou « non connecté » à côté de leur nom. **Utiliser ce
contrôleur** l'allume ou l'éteint ; chaque contrôleur garde sa propre table de liaisons.

Pour relier une commande, appuyez sur **Apprendre…** à côté du contrôleur, cliquez sur la
commande dans la fiche (Platine A, Platine B, Table, Pads ou Musique), puis bougez un bouton,
tournez un potentiomètre ou déplacez une tirette sur le contrôleur. Le premier organe bougé est
relié ; la fiche l'affiche à côté de la commande (« Note 12 · ch. 1 »). Échap annule tant qu'une
commande attend. Un clic droit sur une commande, ou sa croix, retire ses liaisons ; « Oublier
toutes les liaisons » vide tout le contrôleur.

Les notes sont lues comme des boutons ; une note-on à vélocité 0 est un relâchement. Les
potentiomètres et les tirettes sont absolus (0 à 127 devient 0 à 1, une molette de hauteur de ton
utilise ses 14 bits) sauf si les valeurs reçues pendant l'apprentissage révèlent un encodeur
relatif, qui est alors reconnu tout seul. Une tirette ne prend la main qu'une fois passée par la
valeur déjà à l'écran (à 3 % près) : charger un morceau ne fait donc jamais sauter le volume. Un
plateau peut être relié à **Scratch**, à **Pousser / retenir**, ou au parcours de la musique ; ses
mouvements sont appliqués au plus 120 fois par seconde. Une commande peut avoir plusieurs
organes, et bouger un organe vers une autre commande le détache de la première.

Quand un contrôleur est utilisé, un petit clavier apparaît en haut de la cabine ; son info-bulle
donne le nom du contrôleur, et il clignote à chaque message reçu.

Les voyants et les écrans d'un contrôleur ne sont pas commandés : TuneMender ne fait qu'écouter.

## Les habillages

Six allures, dans les réglages de la cabine : Boîte de nuit, Acier brossé, Noyer et laiton, Néon,
Sorbet et Terminal.
