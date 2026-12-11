# Écrire un habillage pour la cabine de mixage

Un habillage que vous écrivez est un petit fichier texte. TuneMender en livre six — Night club, Acier brossé, Noyer
et laiton, Néon, Sorbet et Terminal. Les trois premiers sont dessinés dans le code et ne peuvent
être changés. Les trois autres sont des fichiers dans [`Skins`](../Skins/) à la racine du dépôt,
installés dans votre dossier au premier lancement de l'application : complets, lisibles, et le
meilleur point de départ pour les vôtres. Tout ce que contient ce dossier est ce que la page
Apparence propose ; il n'y a pas d'autre endroit à regarder.

Un habillage change l'apparence de la cabine. Il ne change jamais ce qu'elle fait : le son, les
gestes, les touches et la contrôleur MIDI sont les mêmes sous tous les habillages.

## En deux minutes

- **Ce que c'est.** Un fichier texte dont le nom finit par `.tmskin`, contenant du JSON : quelques
  valeurs, aucun code. Tous les champs sont facultatifs sauf `name`. Un champ absent garde la
  valeur de l'habillage nommé par `based_on` (Night club, Acier brossé, Noyer et laiton, ou tout
  fichier lisible de votre dossier ; Night club par défaut). Trois lignes suffisent pour changer
  deux couleurs.
- **Où il va.** Dans le dossier des habillages. Ouvrez-le par
  **Réglages de la cabine › Apparence › Ouvrir le dossier des habillages**. C'est
  `~/Library/Application Support/TuneMender/Skins`.
- **Comment il apparaît.** Dès que son fichier est dans le dossier, l'habillage apparaît dans la
  liste de **Réglages de la cabine › Apparence**. Choisissez-le : la cabine change aussitôt.
  Enregistrez le fichier de nouveau, et la cabine change encore : gardez la cabine d'un côté et
  votre éditeur de l'autre.
- **Ce qu'il peut faire.** Choisir les couleurs et la typographie, dessiner les boutons, les
  potentiomètres, les curseurs et les platines autrement, agrandir ou réduire un peu les commandes,
  et ranger les blocs de la cabine : la table, les deux grandes courbes, les disques, les rangées
  d'une platine, le bas.
- **Ce qu'il ne peut pas faire.** Rien d'autre. Un habillage contient des valeurs et n'exécute
  rien. Il ne peut ni lire ni écrire un fichier, ni joindre le réseau, ni dessiner une image, ni
  transporter une police. Il n'a aucun accès à votre musique ni à vos fichiers.
- **Le partager.** Un habillage est son unique fichier : envoyez-le, et celui qui le reçoit le
  dépose sur la fenêtre de TuneMender, ou le met dans son dossier des habillages.

N'importe quel éditeur de texte fera l'affaire : TextEdit (en texte brut : **Format › Convertir
au format texte**), BBEdit, Visual Studio Code… Le JSON est strict : une virgule manquante ou un
guillemet de la mauvaise sorte rend le fichier illisible, et la page Apparence le montre alors
grisé avec la raison.

## Votre premier habillage

1. Ouvrez **Réglages de la cabine › Apparence** et cliquez sur **Ouvrir le dossier des
   habillages**.
2. Dans ce dossier, créez un fichier nommé `mon.tmskin` et collez-y ceci :

```json
{
  "name": "Le mien",
  "based_on": "night",
  "deck_a": "#FF7A18",
  "deck_b": "#18C4FF"
}
```

3. Enregistrez. Dans **Apparence**, la liste montre maintenant **Le mien**. Choisissez-le : la
   platine A est orange, la platine B bleue, et tout le reste ressemble encore à Night club.
4. Remplacez `"#FF7A18"` par `"#B8FF3C"` et enregistrez de nouveau. La cabine suit à la relecture
   du dossier — en deux secondes environ — sans rien rouvrir.

Ce que vous avez écrit :

- `name` est le nom montré dans la page Apparence. Il est obligatoire.
- `based_on` nomme l'habillage dont viennent tous les champs absents. Ici Night club fournit les
  autres couleurs, les arrondis, la typographie, le halo et la disposition.
- `deck_a` et `deck_b` sont les couleurs des deux platines : la teinte du disque, les lampes de son
  volume, son bouton de lecture, sa pochette, l'en-tête de sa liste, le contour de sa courbe.
- Une couleur s'écrit `"#RRGGBB"`, ou `"#RRGGBBAA"` quand elle doit être transparente. Un dégradé
  est une liste de deux couleurs exactement : celle du haut, puis celle du bas.

Pour partir d'un fichier complet, utilisez **Dupliquer cet habillage…** : il écrit tous les champs
de l'habillage choisi dans `<nom> copie.tmskin` et choisit la copie. Toutes les valeurs sont alors
sous vos yeux.

## Le fichier

```json
{
  "name": "Le mien",
  "based_on": "studio",
  "accent": "#7ED0A0",
  "button_style": "flat",
  "button_corner": 10,
  "control_scale": 1.15,
  "layout": {
    "mixer": "bottom",
    "waves": "top",
    "platter": "hidden",
    "deck_order": ["screen", "overview", "marks", "loops", "jumps", "transport"],
    "lower": "collapsed"
  }
}
```

### Couleurs et caractère

| Champ | Valeur | Ce qu'il colore |
|---|---|---|
| `backdrop` | dégradé de deux couleurs | Toute la fenêtre derrière la cabine, de haut en bas. |
| `plate` | dégradé de deux couleurs | Les plaques où sont posés les platines, la table, la ligne d'enchaînement et les pages. |
| `edge` | couleur | Le fin trait des plaques, des écrans, du tableau des morceaux et des panneaux. |
| `corner` | nombre, 0 à 28 | L'arrondi des plaques et des panneaux. 0 est un coin carré. |
| `text` | couleur | Les titres et l'écriture des commandes. |
| `dim` | couleur | L'écriture secondaire : libellés sous les potentiomètres et les curseurs, états vides, repères d'un curseur. |
| `deck_a` | couleur | La platine A : teinte de son disque, bouton de lecture, volume, pochette et courbe. |
| `deck_b` | couleur | La platine B, de la même façon. |
| `accent` | couleur | Ce qui n'appartient à aucune platine : Cue, le repère du crossfader, le volume de la salle, la ligne d'enchaînement, les guides. |
| `knob` | dégradé de deux couleurs | Le corps des potentiomètres, de haut en bas. |
| `knob_mark` | couleur | Le trait qui montre où pointe un potentiomètre. |
| `cap` | dégradé de deux couleurs | La tête des curseurs, de haut en bas (de gauche à droite quand le curseur est couché). |
| `slot` | couleur | La rainure d'un curseur, l'arc d'un potentiomètre, les lampes éteintes d'un vumètre. |
| `button_face` | couleur | La face d'un bouton non allumé, et l'état d'une ligne de liste au repos. |
| `screen` | couleur | Le fond des petits écrans : en-tête d'une platine, courbes, tableaux de morceaux. |
| `screen_text` | couleur | L'écriture sur ces écrans. |
| `disc` | dégradé de deux couleurs | Le disque (ou la roue) et l'en-tête du tableau des morceaux. |
| `groove` | couleur | Les sillons du disque, et les traits à l'intérieur d'une platine. |
| `metal` | dégradé de deux couleurs | Le plateau sous le disque, les vis, le bord de la roue. |
| `wave_low` | couleur | Le bas de chaque courbe (grosse caisse, basses). |
| `wave_mid` | couleur | Le milieu de la courbe (voix, instruments). |
| `wave_high` | couleur | Le haut de la courbe (cymbales, air). |
| `font` | `"default"`, `"rounded"`, `"monospaced"`, `"serif"` | La typographie de toute l'écriture de la cabine. |
| `glow` | nombre, 0 à 1 | Combien les choses allumées rayonnent : boutons, arcs d'un potentiomètre, ligne de lecture. |
| `screws` | `true` ou `false` | Quatre vis aux coins de chaque plaque. |
| `scheme` | `"dark"` ou `"light"` | Dit au système si la cabine est une surface sombre ou claire, ce qui choisit l'encre de plusieurs petits éléments. |

Où va chaque couleur :

```
┌──────────────────────────────────────────────────────────────┐
│ backdrop ─ toute la fenêtre                                  │
│  ┌────────────────────────────────────────────────────────┐  │
│  │ plate ─ une plaque, bordée par edge, arrondie par corner│  │
│  │  screen ─ un écran, son écriture screen_text           │  │
│  │  deck_a ●────● deck_b    accent ■                       │  │
│  │  text : les titres     dim : les petits libellés        │  │
│  │  wave_low ▂▂  wave_mid ▅▅  wave_high ▇▇                │  │
│  │  button_face [ Play ]   slot ▭   cap ▮   knob ●        │  │
│  └────────────────────────────────────────────────────────┘  │
└──────────────────────────────────────────────────────────────┘
```

### Style et taille des commandes

Ces champs changent la façon dont les commandes partagées sont dessinées. Ce sont les mêmes champs
partout dans la cabine et dans les dessins du guide : un bouton est un bouton partout.

| Champ | Valeur | Effet |
|---|---|---|
| `button_style` | `"raised"` (défaut), `"flat"`, `"outlined"`, `"glass"` | `raised` est le dessin des habillages fournis avec l'application : une face, un dégradé allumé, une ombre. `flat` est un aplat sans relief. `outlined` garde le fond transparent et dessine le trait de la couleur du bouton. `glass` est un aplat translucide. |
| `button_corner` | nombre, 0 à 16 | L'arrondi des boutons, dans les unités de la cabine. Absent, il suit `corner` comme le font les habillages intégrés. |
| `knob_style` | `"dial"` (défaut), `"flat"`, `"ring"` | `dial` est le potentiomètre en dégradé des habillages intégrés. `flat` est un disque uni avec son trait. `ring` met la valeur en anneau autour d'un centre uni. |
| `fader_style` | `"cap"` (défaut), `"bar"` | `cap` est une tête sur une rainure. `bar` est une barre pleine qui se remplit depuis le bout où la valeur grandit. |
| `platter_style` | `"record"` (défaut), `"flat"` | `record` est le disque (ou la roue CD) des habillages intégrés. `flat` est un disque uni, la pochette au centre et le trait qui montre qu'il tourne. |
| `control_scale` | nombre, 0,85 à 1,3 | La taille des boutons, des potentiomètres et des curseurs. À 0,85 ils sont un peu plus petits ; à 1,3 un peu plus grands. La cabine replie toujours son bas quand tout ne tient plus dans la fenêtre : rien ne se chevauche ni ne sort de la fenêtre. |
| `label_size` | nombre, 0,85 à 1,3 | La taille des petits libellés sous les commandes. |

Les trois dessins, côte à côte :

```
 raised        flat          outlined      glass
┌────────┐    ┌────────┐    ┌ ─ ─ ─ ─┐    ┌────────┐
│  Play  │    │  Play  │    │  Play  │    │  Play  │
└────────┘    └────────┘    └ ─ ─ ─ ─┘    └────────┘
 ombre         sans relief   transparent    translucide

 dial          flat          ring
   ╭───╮         ╭───╮         ╭───╮
  │  ●  │        │  ●  │        │ ◯ │   la valeur se lit en anneau
   ╰───╯         ╰───╯         ╰───╯

 cap           bar
  ▭             ▓
  ▯             ▓
  ▯             ░
```

### Disposition

Un habillage peut ranger autrement les blocs de la cabine. Il n'y a pas de coordonnées : chaque
bloc est nommé, et la cabine sait toujours s'adapter à la fenêtre.

```json
"layout": {
  "mixer": "centre",
  "waves": "top",
  "platter": "outer",
  "deck_order": ["screen", "overview", "marks", "loops", "jumps", "transport"],
  "lower": "shown"
}
```

#### `layout.mixer`

```
 centre (défaut)             bottom
┌────────┬─────────┬──────┐  ┌──────────┬──────────┐
│ deck A │  table  │ deck B│ │  deck A  │  deck B  │
└────────┴─────────┴──────┘  ├──────────┴──────────┤
                             │       table         │
                             └─────────────────────┘

 left                        right
┌─────────┬────────┬──────┐  ┌──────┬────────┬─────────┐
│  table  │ deck A │ deck B│ │ deck A│ deck B │  table  │
└─────────┴────────┴──────┘  └──────┴────────┴─────────┘
```

`bottom` met les deux platines côte à côte et la table en bande sous elles. `left` et `right`
mettent la table à côté des deux platines.

#### `layout.waves`

```
 top (défaut)                bottom                     hidden
┌────────────────────┐      ┌────────────────────┐      ┌────────────────────┐
│  courbe A          │      │  deck A   deck B   │      │  deck A   deck B   │
│  courbe B          │      │  courbe A          │      │                    │
│  deck A   deck B   │      │  courbe B          │      │  les courbes des   │
│  les courbes des   │      │  les courbes des   │      │  platines restent  │
│  platines          │      │  platines          │      │                    │
└────────────────────┘      └────────────────────┘      └────────────────────┘
```

`hidden` cache seulement les deux grandes courbes. La courbe du morceau entier et les repères de
chaque platine restent où ils sont.

#### `layout.platter`

```
 outer (défaut)              inner                       hidden
┌────────────────────┐      ┌────────────────────┐      ┌────────────────────┐
│ tempo  ◉  commandes│      │ tempo  commandes ◉ │      │ tempo  commandes   │
│  platine A : disque│      │  platine A : disque│      │  platine A : rien  │
│ tempo  commandes ◉ │      │ tempo  ◉ commandes │      │ tempo  commandes   │
│  platine B : disque│      │  platine B : disque│      │  platine B : rien  │
└────────────────────┘      └────────────────────┘      └────────────────────┘
```

`outer` est le dessin des habillages intégrés. `inner` amène le disque vers la table (la table de
mixage). `hidden` retire le disque ; sa place va à la courbe du morceau entier et aux repères.

#### `layout.deck_order`

Les rangées d'une platine, dans l'ordre où elles sont dessinées :

| Rangée | Ce que c'est |
|---|---|
| `screen` | L'en-tête de la platine : titre, artiste, tempo, tonalité, temps, et la ligne des états. |
| `overview` | Le morceau entier, du début à la fin. |
| `marks` | Les huit repères. |
| `loops` | La boucle et ses longueurs. |
| `jumps` | In et Out, le saut en temps, Slip. |
| `transport` | Cue, lecture et Sync, toujours montrée. |

Une rangée absente de la liste n'est pas dessinée. `transport` fait exception : si elle manque,
elle est quand même montrée, en dernier. Une liste vide ne montre donc que la rangée de transport.

```json
"deck_order": ["screen", "overview", "marks", "loops", "jumps", "transport"]
```

Donner les rangées dans cet ordre revient à ne pas écrire `deck_order`. Tout autre ordre, ou une
rangée absente, dessine la platine rangée par rangée, dans l'ordre donné.

#### `layout.lower`

- `"shown"` (défaut) : la musique, les effets, les pads et les écrans sont ouverts sous la cabine,
  comme d'habitude.
- `"collapsed"` : le bas est replié quand l'habillage arrive. Le bouton qui montre la musique, en
  haut de la cabine, le rouvre comme d'habitude.

### Ce qu'un habillage ne retire jamais

Un habillage ne peut pas retirer ce qu'il faut pour jouer : lecture/pause et Cue de chaque platine,
le crossfader, les deux volumes des platines et le volume de la salle, l'enregistrement, l'aide et
les réglages. Il ne peut pas retirer la table ni la rangée de transport. Le mode **Simple** ignore
`layout` (la cabine simple a sa propre page) mais prend toutes les couleurs et tous les styles. La
vue à une platine (Advanced, A ou B) applique `deck_order`, `platter` et les styles ; sa table et
ses courbes gardent la règle de la version 056.

## Limites

- Un fichier fait au plus **256 Ko**.
- Le dossier contient au plus **200 habillages**. Les autres sont laissés de côté, et la page
  Apparence le dit.
- Un dégradé est une liste de **deux** couleurs exactement.
- `corner` va de 0 à 28, `button_corner` de 0 à 16, `glow` de 0 à 1, `control_scale` et
  `label_size` de 0,85 à 1,3.
- Les champs inconnus sont ignorés : un fichier écrit pour une version plus récente reste lisible
  par celle-ci.

## Quand un habillage ne marche pas

Un fichier illisible reste dans la liste, grisé, avec son erreur sous son nom. Il ne peut pas être
choisi, et la cabine garde l'habillage choisi avant lui.

L'erreur nomme le champ et ce qui n'allait pas :

| Message | Cause | Correction |
|---|---|---|
| Unreadable colour "bleu" in deck_a. | La couleur n'est pas `#RRGGBB` ou `#RRGGBBAA`. | Écrivez six ou huit chiffres hexadécimaux après le `#`. |
| A gradient needs two colours in backdrop. | Une couleur, ou trois. | Donnez exactement deux couleurs : haut, puis bas. |
| Out of range: 40 in corner (0 to 28). | Un nombre hors de ses bornes. | Ramenez-le dans l'intervalle. |
| Unknown value "wheel" in knob_style. | Un mot qui n'est pas l'une des valeurs permises. | Utilisez une des valeurs des tableaux ci-dessus. |
| Unknown base skin "plaid" in based_on. | La base n'est pas dessinée dans le code et aucun fichier lisible du dossier ne porte ce nom. | Utilisez `night`, `steel`, `studio`, ou le nom du fichier d'un autre habillage du dossier. |
| The skin has no name: the "name" field is missing or empty. | Pas de nom, ou un nom vide. | Donnez-lui un nom. |
| The file is not valid JSON: … | Une virgule manquante, un guillemet de la mauvaise sorte, une virgule de trop. | Corrigez le JSON. |
| The file is too large (at most 256 KB). | Le fichier est plus lourd qu'un habillage ne peut l'être. | Retirez ce qui n'est pas utile ; un habillage n'a pas d'images. |

Une fois le fichier enregistré, la liste et la cabine se mettent à jour d'elles-mêmes.

## Nommer, choisir, retirer

- Le nom du fichier est l'identité de l'habillage : `mon.tmskin` est l'habillage `mon`. Deux
  fichiers ne peuvent pas porter le même nom dans un dossier ; changer le champ `name` change ce
  qui est montré, pas l'identité.
- Un fichier nommé `night.tmskin`, `steel.tmskin` ou `studio.tmskin` est montré avec l'erreur
  **This name is reserved by the application.** Ces trois-là sont dessinés dans le code et ne
  peuvent pas être remplacés.
- Un habillage peut être fondé sur un autre fichier du dossier, tant que la chaîne aboutit à un
  habillage dessiné dans le code : une base absente, un fichier fondé sur lui-même ou un cycle
  entre fichiers ne peuvent pas être lus, et l'erreur nomme les fichiers.
- Si le fichier choisi disparaît, la cabine revient à Night club sans message bloquant. Remettez le
  fichier et choisissez-le de nouveau quand vous le voulez.
- **Dupliquer cet habillage…** écrit un `<nom> copie.tmskin` complet et le choisit.
- **Importer…** copie un `.tmskin` dans le dossier. Un fichier du même nom est remplacé après
  confirmation. Un `.tmskin` déposé sur la fenêtre de TuneMender est importé de la même façon.
- Le menu d'un habillage du dossier offre **Afficher dans le Finder**, **Dupliquer** et
  **Supprimer** (son fichier va à la corbeille, après confirmation). Si c'était l'habillage choisi,
  la cabine revient à Night club. Les fichiers fournis sont des fichiers comme les autres : ils
  peuvent être changés, dupliqués et supprimés.
- **Restore the supplied skins** remet les fichiers fournis dans le dossier. Si des fichiers du
  dossier diffèrent de ceux fournis, une confirmation d'abord : **Replace** réécrit tous les
  fichiers fournis ; **Keep mine** ne restaure que les manquants.

## Exemples à lire

Les trois habillages fournis sous forme de fichiers sont dans [`Skins`](../Skins/) à la racine du
dépôt : [`neon.tmskin`](../Skins/neon.tmskin), [`sorbet.tmskin`](../Skins/sorbet.tmskin) et
[`terminal.tmskin`](../Skins/terminal.tmskin). Chacun est complet — tous les champs sont écrits —
et ils sont installés dans votre dossier : c'est le meilleur point de départ, dupliquez-en un et
modifiez la copie.

Deux habillages complets sont dans [`docs/examples`](examples) :

- [`daylight.tmskin`](examples/daylight.tmskin) : une cabine claire, des boutons plats, un
  potentiomètre en anneau et un curseur en barre, fondée sur Sorbet.
- [`low-table.tmskin`](examples/low-table.tmskin) : la table en bande sous les deux platines, pas
  de disque, les courbes sous les platines, fondée sur Night club.

Copiez l'un ou l'autre dans votre dossier des habillages et choisissez-le. Le guide anglais est
[skins.md](skins.md).
