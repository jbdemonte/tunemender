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

Sous les platines, **Musique** est un tableau : pochette, titre, artiste, album, BPM, durée, et
où en est le morceau (sur une platine, dans une liste, déjà joué). À gauche, où chercher : toute
la collection, un album, un artiste, un genre, une playlist, ou ce qui a **déjà été joué**.

- Tapez quelques lettres dans la recherche (`⌘F`).
- Cliquez sur le nom d'une colonne pour trier.
- **A** ou **B**, au survol d'une ligne, pose le morceau sur la platine. Un double clic le pose
  sur la platine qui ne joue pas. On peut aussi le glisser sur une platine ou sur une liste.
  Un clic avec `⌘` ou `⇧` prend plusieurs lignes : glissées, elles partent ensemble.
- Au clavier : `↑` `↓` parcourent, `⇧←` et `⇧→` posent sur A ou B, `↩` ajoute à la suite.
- **Analyser les tempos** lit les morceaux affichés (500 au plus) pour remplir la colonne BPM à
  l'avance. Sans cela, un tempo est trouvé quand son morceau arrive sur une platine.

Une platine que la salle entend est protégée : pour remplacer son morceau, tenez Option.

De chaque côté, **À suivre sur A** et **À suivre sur B** sont les files des platines : on y
dépose des morceaux, on les réordonne en glissant, on les replie pour laisser la place au
tableau. La flèche en tête de liste dit si le morceau suivant part tout seul.

Les platines lisent les MP3, M4A, FLAC et WAV.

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
- **Le tempo d'un morceau** est trouvé à son premier chargement, puis gardé. S'il est lu deux
  fois trop vite ou trop lent, ou si les temps tombent à côté du pied, clic droit sur le tempo.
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
- En Avancé : **Repères 1 à 4**, **Boucle** avec **½** et **2×**, **Verrou de ton** (les notes
  gardent leur hauteur quand le tempo change), lecture à l'envers, **Frein** et **Spin**.

Les deux bandes du haut montrent les deux morceaux qui défilent sous un trait fixe, graves,
médiums et aigus chacun dans sa couleur, avec les temps et le numéro de chaque mesure : alignez
les temps de l'un sur ceux de l'autre. Les loupes montrent de 4 à 16 secondes.

## La table

Par platine : aigus, médiums et basses (chacun coupe complètement), la tirette de volume et son
niveau ; en Avancé, le gain et un filtre (à gauche les aigus s'en vont, à droite les graves). Au
milieu, le niveau de la salle en décibels, avec une lampe rouge quand c'est trop fort, et son
volume. En bas, le curseur de fondu.

Tant qu'on tient une commande, sa valeur s'affiche. Un double clic la remet au repos ; Maj la
rend dix fois plus fine. Rien ne bouge par accident : un clic simple sur un bouton ne change
rien, un clic à côté d'une tirette ne la fait pas sauter, et la molette de la souris n'agit
qu'après un instant de repos sur la commande.

## Le casque

Pour entendre un morceau avant la salle, le Mac a besoin d'**une seconde sortie son** : un écran
qui a du son, une carte son USB, un casque USB. (Ses haut-parleurs et sa prise casque sont une
seule et même sortie.) Choisissez la salle et le casque dans les réglages de la cabine. Le bouton
casque d'une platine l'envoie au casque, et le bouton **Salle** à côté, sous le titre de la platine, la laisse entrer dans
la salle : les deux, l'un ou l'autre, ou aucun. Éteignez le haut-parleur pour écouter un morceau
au casque seul ; **Enchaîner vers** cette platine le rallume. **Cue/Mix** (Avancé) va de ce
qui est préécouté à ce que la salle entend. Les sorties sans fil jouent en retard : trop pour
caler à l'oreille.

## Effets et micro

Deux effets, chacun sur la platine A, la platine B, le micro ou tout le mix : écho, réverbération,
flanger, phaser, balayage, crusher, roll et gate, réglés en temps du morceau. Un effet en marche
s'affiche en haut de la cabine, même quand son onglet est fermé.

Le micro a son niveau, ses graves, ses aigus, un coupe-bas, et le **Talkover** : de combien la
musique s'efface quand quelqu'un parle. macOS demande la première fois si TuneMender peut
écouter ; il n'écoute que pendant que le micro est ouvert, ce que la cabine rappelle en haut.

## Les écrans

L'onglet **Écrans** montre chaque panneau, en direct et en petit. Ouvrez-en un sur n'importe quel
écran, en fenêtre ou en plein écran, choisissez sa scène, laissez-le en changer tout seul,
passez-le au noir et ramenez-le. Rien ne s'affiche sur un écran projeté que sa scène.

## Enregistrer

**Rec** écrit ce que la salle entend, voix comprise, dans un fichier M4A ou WAV de votre choix.

## Les réglages de la cabine

Le bouton à curseurs, en haut à droite, range ce qu'on règle une fois :

- **Son** : la sortie de la salle, celle du casque, le micro.
- **Platines** : vinyle ou lecteur CD pour chacune (un vinyle met un instant à partir et à
  s'arrêter ; le bord d'une molette de CD pousse ou retient, son dessus scratche), la plage du
  tempo (±6 à ±50 %), le curseur de fondu en fondu ou en coupe.
- **Mix auto** : la durée d'un enchaînement, en temps.
- **Aspect** : l'habillage, la taille (compacte, 100, 125 ou 150 %), les bulles d'aide.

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

## Les habillages

Six allures, dans les réglages de la cabine : Boîte de nuit, Acier brossé, Noyer et laiton, Néon,
Sorbet et Terminal.
