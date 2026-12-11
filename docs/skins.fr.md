# Écrire un habillage pour la cabine de mixage

Un habillage que vous écrivez est un petit fichier texte. TuneMender en livre quatorze — Boîte de
nuit, Acier brossé, Noyer et laiton, Hi-Fi 1985, Grand Prix, Néon, Sorbet, Terminal, Nordic,
Cargo, Verre, Industrial, MP3 1999 et Studio Pro. Les trois premiers sont dessinés dans le code et
ne peuvent être changés. Les onze autres sont des fichiers dans [`Skins`](../Skins/) à la racine du dépôt,
installés dans votre dossier au premier lancement de l'application : complets, lisibles, et le
meilleur point de départ pour les vôtres. Tout ce que contient ce dossier est ce que la page
Aspect propose ; il n'y a pas d'autre endroit à regarder.

Un habillage change l'apparence de la cabine. Il ne change jamais ce qu'elle fait : le son, les
gestes, les touches et la contrôleur MIDI sont les mêmes sous tous les habillages.

## En deux minutes

- **Ce que c'est.** Un fichier texte dont le nom finit par `.tmskin`, contenant du JSON : quelques
  valeurs, aucun code. Tous les champs sont facultatifs sauf `name`. Un champ absent garde la
  valeur de l'habillage nommé par `based_on` (Boîte de nuit, Acier brossé, Noyer et laiton, ou tout
  fichier lisible de votre dossier ; Boîte de nuit par défaut). Trois lignes suffisent pour changer
  deux couleurs.
- **Où il va.** Dans le dossier des habillages. Ouvrez-le par
  **Réglages de la cabine › Aspect › Ouvrir le dossier des habillages**. C'est
  `~/Library/Application Support/TuneMender/Skins`.
- **Comment il apparaît.** Dès que son fichier est dans le dossier, l'habillage apparaît dans la
  liste de **Réglages de la cabine › Aspect**. Choisissez-le : la cabine change aussitôt.
  Enregistrez le fichier de nouveau, et la cabine change encore : gardez la cabine d'un côté et
  votre éditeur de l'autre.
- **Ce qu'il peut faire.** Choisir les couleurs et la typographie, dessiner les boutons, les
  potentiomètres, les curseurs, les platines et les vumètres autrement, agrandir ou réduire un peu
  les commandes, et ranger les blocs de la cabine : la table, les deux grandes courbes, les disques,
  les rangées d'une platine, le bas.
- **Ce qu'il ne peut pas faire.** Rien d'autre. Un habillage contient des valeurs et n'exécute
  rien. Il ne peut ni lire ni écrire un fichier, ni joindre le réseau, ni dessiner une image, ni
  transporter une police. Il n'a aucun accès à votre musique ni à vos fichiers.
- **Le partager.** Un habillage est son unique fichier : envoyez-le, et celui qui le reçoit le
  dépose sur la fenêtre de TuneMender, ou le met dans son dossier des habillages.

N'importe quel éditeur de texte fera l'affaire : TextEdit (en texte brut : **Format › Convertir
au format texte**), BBEdit, Visual Studio Code… Le JSON est strict : une virgule manquante ou un
guillemet de la mauvaise sorte rend le fichier illisible, et la page Aspect le montre alors
grisé avec la raison.

## Votre premier habillage

1. Ouvrez **Réglages de la cabine › Aspect** et cliquez sur **Ouvrir le dossier des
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

3. Enregistrez. Dans **Aspect**, la liste montre maintenant **Le mien**. Choisissez-le : la
   platine A est orange, la platine B bleue, et tout le reste ressemble encore à Boîte de nuit.
4. Remplacez `"#FF7A18"` par `"#B8FF3C"` et enregistrez de nouveau. La cabine suit à la relecture
   du dossier — en deux secondes environ — sans rien rouvrir.

Ce que vous avez écrit :

- `name` est le nom montré dans la page Aspect. Il est obligatoire.
- `based_on` nomme l'habillage dont viennent tous les champs absents. Ici Boîte de nuit fournit les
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
| `knob_style` | `"dial"` (défaut), `"flat"`, `"ring"`, `"vintage"`, `"segmented"`, `"pointer"` | `dial` est le potentiomètre en dégradé des habillages intégrés. `flat` est un disque uni avec son trait. `ring` met la valeur en anneau autour d'un centre uni. Les trois derniers sont des dessins de la version 2 ; `controls.knob` ci-dessous en donne les champs. |
| `fader_style` | `"cap"` (défaut), `"bar"`, `"segmented"` | `cap` est une tête sur une rainure. `bar` est une barre pleine qui se remplit depuis le bout où la valeur grandit. `segmented` allume des segments proportionnellement à la position. |
| `platter_style` | `"record"` (défaut), `"flat"`, `"jog"`, `"mechanical"`, `"segmented"` | `record` est le disque (ou la roue CD) des habillages intégrés. `flat` est un disque uni, la pochette au centre et le trait qui montre qu'il tourne. `jog` est une couronne graduée autour d'un disque uni ; `mechanical` une couronne à double biseau avec quatre vis ; `segmented` une couronne coupée en secteurs. |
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

### Version 2 : surfaces, rôles, états, zones

Les objets ci-dessous sont lus quoi que dise `schema_version` ; le nombre dit seulement quelle
version a écrit le fichier.

| Champ | Valeur | Effet |
|---|---|---|
| `schema_version` | entier, absent = 1 | `1` et `2` sont lus. Un nombre plus grand charge avec un avertissement : la tuile dit que le fichier a été écrit pour un TuneMender plus récent. |
| `metadata` | objet | Du texte sur le fichier : `author` (128 caractères), `description` (512), `version` (32), `license` (64), `tags` (12 étiquettes de 32 caractères). La description et l'auteur forment l'infobulle de la tuile. |

Les objets imbriqués (ceux ci-dessous, et `layout`) fusionnent champ par champ le long de
`based_on` : le parent d'abord, l'enfant par-dessus. Les tableaux comme `backdrop`, `deck_order`
et un dégradé remplacent ceux du parent en entier. `null` sur un champ connu est une erreur. Un
champ que cette version ne connaît pas est ignoré, et la tuile porte une petite marque :
**Afficher ce qui ne va pas…** liste ce qui a été ignoré et ce qui n'est pas encore dessiné.

Les formes version 1 et version 2 d'une même propriété sont la même propriété : `button_style` est
`controls.button.style`, `button_corner` est `controls.button.corner`, et `corner` est
`surfaces.panel.corner`. Chaque fichier est d'abord normalisé (ses champs version 1 deviennent ces
propriétés version 2, la forme version 2 gagnant dans le fichier), puis les fichiers fusionnent. Un
enfant écrit en version 1 écrase donc un parent écrit en version 2, et réciproquement.

**`"@native"`** peut s'écrire à la place de la valeur de tout champ version 2, et à la place de tout
objet version 2 (un rôle de surface, `controls.button`, un rôle, un état, `states`, `surfaces`,
`controls`, `zones`, une zone). Il veut dire « rien n'est dit ici » : ce que `based_on` disait de ce
champ ou de cet objet est retiré, et la cascade continue comme s'il n'avait jamais été écrit — la
valeur vient alors d'un niveau moins précis, et finalement de ce que dessine la version 1. Ce n'est
ni « la valeur du parent », ni zéro. `"@native"` est refusé dans un champ version 1 (un champ
version 1 se remet en écrivant sa valeur). Un habillage dupliqué ne contient jamais `"@native"` :
Dupliquer écrit le résultat fusionné.

#### Jetons de couleur

Les nouveaux champs de couleur (`fill`, `border_color`, `inner_border_color`, `texture_color`,
`indicator_color` et les couleurs des `states`) acceptent un jeton en plus d'une couleur :

| Jeton | Couleur |
|---|---|
| `@deck_a` / `@deck_b` | La couleur de la platine A ou B. |
| `@deck` | La couleur de la platine dont dépend la commande ou la surface (`zones.deck_a`/`deck_b`, ou la teinte propre de la commande quand elle en a une) ; l'accent ailleurs. |
| `@accent` / `@text` / `@dim` / `@screen_text` | Le champ du même nom. |

Les jetons sont résolus en dernier, dans le contexte. Ils sont refusés dans les champs de couleur de
la version 1 (`deck_a`, `edge`, `backdrop`…) : ceux-là ne prennent qu'une couleur.

#### `surfaces`

Rôles : `panel` (les plaques des platines, de la table, des panneaux et des pages) et `screen`
(l'écran d'une platine derrière son titre et son temps, et les creux des courbes). Les fenêtres de
la cabine, Aspect comprise, sont sans zone : elles prennent toujours les styles globaux.

| Champ | Valeurs | Défaut (ce qui était dessiné avant) |
|---|---|---|
| `fill` | une peinture, ou un dégradé de deux peintures de haut en bas | `plate` (panel) / `screen` (screen) |
| `corner` | 0 à 28 pt | le `corner` de la version 1 (panel) / l'arrondi d'aujourd'hui (screen) |
| `shape` | `rounded`, `rectangle`, `chamfered` | `rounded` |
| `chamfer` | 0 à 12 pt, pour `chamfered` : quatre coins coupés de `min(chamfer, w/4, h/4)` | 6 |
| `border_width` | 0 à 3 pt | 1 (panel) / celui d'aujourd'hui (screen) |
| `border_color` | peinture | `edge` |
| `inner_border_width` | 0 à 2 pt, dessiné à l'intérieur du bord | 0 |
| `inner_border_color` | peinture | `edge` |
| `relief` | 0 à 1 : un bord clair en haut et sombre en bas, à l'intérieur de la forme | 0 |
| `shadow` | `none`, `soft`, `hard` | celui d'aujourd'hui (panel : soft ; screen : none) |
| `texture` | `none`, `grain`, `brushed`, `carbon`, `grid`, `scanlines` | `none` |
| `texture_opacity` | 0 à 0,25 | 0,08 |
| `texture_scale` | 0,5 à 3 | 1 |
| `texture_color` | peinture | blanc sur un thème sombre, noir sur un thème clair |
| `texture_angle` | 0 à 359 degrés, rotation du motif | 0 |

La texture est une petite tuile (128×128 pt au plus) dessinée une fois par l'application à
l'échelle de l'écran, répétée derrière le contenu et découpée à la forme ; elle ne se clique jamais.
Le cache tient au plus 32 tuiles et 16 Mio de données de pixels (octets par ligne × hauteur, donc
une tuile Retina compte quatre fois), en retirant d'abord la moins récemment utilisée ; il est vidé
quand l'habillage choisi change. Les quatre vis (`screws`) restent sur toute forme.

#### `controls`

`controls.button` dessine tous les boutons de la cabine, et est le parent de chaque rôle.

| Champ | Valeurs | Défaut |
|---|---|---|
| `style` | `raised`, `flat`, `outlined`, `glass`, `bevel` | le `button_style` de la version 1 |
| `shape` | `rounded`, `rectangle`, `capsule`, `chamfered`, `circle` | `rounded` |
| `chamfer` | 0 à 12 pt, pour `chamfered` | 4 |
| `corner` | 0 à 16 pt | le `button_corner` de la version 1 |
| `border_width` | 0 à 3 pt | 1 |
| `indicator` | `none`, `dot`, `stripe`, `corner` — montré seulement quand le bouton est allumé | `none` |
| `indicator_color` | couleur ou jeton | `@deck` |
| `icon_scale` | 0,85 à 1,25 | 1 |

`circle` dessine un cercle du plus petit côté du bouton, centré dans son cadre ; le cadre et ce qui
se clique ne changent pas. Une forme décorative ne change jamais la taille d'une commande. `bevel`
est une face au bord clair en haut à gauche et sombre en bas à droite ; pendant l'appui le bouton
garde l'effet d'aujourd'hui (le léger rétrécissement), et le biseau n'est pas retourné.

`controls.roles.<role>` est un objet avec les mêmes champs, qui écrase `controls.button` champ par
champ. Les rôles sont `default`, `play`, `cue`, `sync`, `pad`, `loop`, `transport`, `record`,
`toggle` et `navigation`. La cabine les pose là où c'est évident : Play/Pause, Cue et Sync ; les
repères et les pads de l'onglet Pads ; les boutons de boucle et leurs tailles ; In, Out et Exit ;
le frein, le retour arrière, les sauts et les poussées ; Rec ; les interrupteurs qui restent
allumés ; le retour, les onglets et les panneaux. Tout autre bouton garde `default`, donc un rôle
oublié se dessine comme d'habitude.

#### `states`

Chaque style de commande peut tenir un objet `states`. Ses clés sont `normal`, `active`,
`assigned`, `pressed`, `hover`, `disabled` et `focused` ; chacune tient `fill` (une peinture ou un
dégradé), `text` (peinture), `border` (peinture), `glow` (0 à 1) et `opacity` (0 à 1). Elles
s'héritent et fusionnent comme tout objet imbriqué : état par état, puis champ par champ. Chaque
champ d'un état est facultatif : absent, il garde la valeur héritée, puis ce que le style dessine
nativement pour cet état aujourd'hui (`opacity` vaut 1).

**Cette version dessine `normal`, `active`, `assigned`, `pressed`, `hover` et `disabled`** :
`normal` est le bouton éteint, `active` le bouton allumé, `assigned` un pad de repère qui tient une
marque, et les autres sont les états où le pointeur et un contrôle désactivé le mettent. Ils
s'appliquent dans l'ordre **disabled, pressed, active, assigned, hover, normal** : un champ qu'un
état ne nomme pas garde ce que le style dessine nativement pour cet état, et l'appui rétrécit
toujours légèrement le bouton comme avant. `assigned` appartient au seul rôle `pad` : écrit sur un
autre rôle, il est conservé mais donne l'avertissement **Seuls les pads ont cet état.** Un pad sans
état `assigned` garde le dessin d'aujourd'hui d'un pad assigné, l'allumé. `focused` est lu, vérifié et
conservé, mais il n'est jamais dessiné : **TuneMender n'affiche aucun anneau de focus**, et aucun
bouton ne montre de contour quand il a le focus. La tuile dit **Pas dessiné : TuneMender n'affiche
aucun anneau de focus.** Quand `states.active` rend la face allumée égale à la face éteinte, posez
un `indicator` : un état allumé ne doit pas reposer sur la seule couleur.

```json
"controls": {
  "button": {"style": "bevel", "shape": "rectangle", "corner": 2,
             "indicator": "stripe", "indicator_color": "@accent"},
  "roles": {"play": {"shape": "circle", "indicator": "dot"}}
}
```

#### `controls.knob`, `controls.fader`, `controls.platter`, `controls.meter`

Ces quatre familles s'habillent comme les boutons et suivent la même cascade : l'objet de la
famille, puis `controls.roles.<role>`, puis la famille et les rôles de la zone. Un nom de rôle n'est
lu que par sa propre famille : `gain` habille les potentiomètres, `tempo` les curseurs, `master`
les vumètres, et aucun d'eux n'habille un bouton. Un nom de rôle qu'aucune famille ne connaît est
ignoré, et la tuile dit **Not understood, ignored**.

| Famille | Rôles |
|---|---|
| `knob` | `default`, `gain`, `eq_high`, `eq_mid`, `eq_low`, `filter`, `master`, `cue_mix`, `cue_level` |
| `fader` | `default`, `tempo`, `channel`, `cross` |
| `meter` | `default`, `channel`, `master` |
| `platter` | aucun rôle : `zones.deck_a` et `zones.deck_b` distinguent les deux platines |

Ces familles ne prennent pas de `states` dans cette version : un objet `states` sur l'une d'elles
est conservé, et la tuile dit **Pas encore dessiné par cette version**. Un habillage qui ne dit rien
d'une famille garde le dessin de la version 1 au pixel près.

**`controls.knob`**

| Champ | Valeurs | Défaut |
|---|---|---|
| `style` | `dial`, `flat`, `ring`, `vintage`, `segmented`, `pointer` | le `knob_style` de la version 1 |
| `ticks` | 0 à 24 : des repères autour du potentiomètre | 0 (un potentiomètre `segmented` en utilise 12) |
| `tick_length` | 1 à 6 pt | 3 |
| `tick_color` | peinture | `@dim` |
| `indicator` | `line`, `dot`, `arc` | le trait d'aujourd'hui |
| `mark_color` | peinture | le `knob_mark` de la version 1 |
| `mark_width` | 1 à 4 pt | celui d'aujourd'hui |
| `body_fill` | peinture, ou dégradé de deux peintures de haut en bas | le `knob` de la version 1 |
| `track_color` | peinture : la partie éteinte de l'arc | celle d'aujourd'hui |
| `value_color` | peinture : la partie allumée de l'arc | la teinte du potentiomètre (`@deck`) |
| `arc_width` | 1 à 6 pt | celle d'aujourd'hui (4 pour un anneau, 3,5 sinon) |
| `center_mark` | `true` ou `false` : une encoche à la position de repos | `false` |

`vintage` est un disque à biseau avec des repères extérieurs et un trait. `pointer` est un long
trait radial sur un corps uni. `segmented` coupe l'arc en `ticks` secteurs, allumés du repos à la
valeur (donc depuis le centre pour un potentiomètre dont le repos est au milieu, depuis le minimum
sinon). `ring` garde l'arc continu de la version 1. La loi des angles est celle d'aujourd'hui :
trois quarts de tour, de 135° à 405°.

**`controls.fader`**

| Champ | Valeurs | Défaut |
|---|---|---|
| `style` | `cap`, `bar`, `segmented` | le `fader_style` de la version 1 |
| `cap_shape` | `rounded`, `rectangle`, `chamfered` | `rounded` |
| `cap_fill` | peinture, ou dégradé de deux peintures | le `cap` de la version 1 |
| `cap_mark` | `none`, `line`, `double` | celui d'aujourd'hui |
| `track_width` | 2 à 12 pt | celle d'aujourd'hui |
| `track_color` | peinture | le `slot` de la version 1 |
| `value_color` | peinture | celle d'aujourd'hui |
| `segments` | 4 à 40, pour `segmented` | 16 |
| `segment_gap` | 0 à 3 pt | 1 |
| `center_mark` | `true` ou `false` | celui d'aujourd'hui |

La taille de la tête qu'on attrape ne change pas. `segmented` allume les segments
proportionnellement à la position, et le dernier peut être partiel. Un curseur couché à deux bouts
(le crossfader) garde un repère de position visible en `bar` et `segmented`.

**`controls.platter`**

| Champ | Valeurs | Défaut |
|---|---|---|
| `style` | `record`, `flat`, `jog`, `mechanical`, `segmented` | le `platter_style` de la version 1 |
| `rim_width` | 2 à 18 pt | celle d'aujourd'hui |
| `rim_fill` | peinture, ou dégradé de deux peintures | le `metal` de la version 1 |
| `rim_ticks` | 0 à 72 | ceux d'aujourd'hui |
| `disc_fill` | peinture, ou dégradé de deux peintures | le `disc` de la version 1 |
| `groove_color` | peinture | le `groove` de la version 1 |
| `groove_count` | 0 à 32 | celui d'aujourd'hui |
| `marker` | `line`, `dot`, `triangle` | celui d'aujourd'hui |
| `marker_color` | peinture | celle d'aujourd'hui |
| `marker_size` | 2 à 10 pt | celle d'aujourd'hui |
| `center` | `artwork`, `label`, `plain` | celui d'aujourd'hui |
| `center_fraction` | 0,20 à 0,65 | celle d'aujourd'hui |

`jog` est une couronne graduée autour d'un disque uni ; `mechanical` une couronne à double biseau
avec quatre vis décoratives ; `segmented` une couronne coupée en `rim_ticks` secteurs (24 quand
vaut 0). La rotation, le repère de position, les gestes et les zones cliquables sont ceux de la
version 1.

**`controls.meter`**

| Champ | Valeurs | Défaut |
|---|---|---|
| `style` | `led`, `segmented`, `continuous`, `analog` | `led` (les lampes d'aujourd'hui) |
| `segments` | 8 à 48 | le nombre de lampes du vumètre |
| `segment_gap` | 0 à 3 pt | celui d'aujourd'hui |
| `low_color`, `mid_color`, `high_color` | peinture | vert, ambre et rouge d'aujourd'hui |
| `off_color` | peinture | celle d'aujourd'hui |
| `peak_hold` | `true` ou `false` : la crête tenue que le vumètre calcule déjà | `true` |
| `peak_color` | peinture | celle d'aujourd'hui |
| `needle_color` | peinture, pour `analog` | `@text` |
| `needle_width` | 1 à 3 pt, pour `analog` | 1,5 |

La loi des décibels, les seuils et la lampe d'écrêtage sont ceux d'aujourd'hui. `continuous` est
une barre unique colorée par les trois zones. `analog` dessine un cadran fixe (arc, quelques
repères, zone rouge) et une aiguille qui suit la même valeur. Un vumètre analogique a besoin d'un
cadre où tourner : quand son cadre fait moins de 24 pt de large, ou qu'il est plus plat que 2:1
(hauteur inférieure à la moitié de la largeur), il retombe sur `continuous`, sans le dire. La zone
rouge garde un repère qui n'est pas une couleur : la lampe d'écrêtage reste.

```json
"controls": {
  "knob": {"style": "vintage", "ticks": 16, "mark_color": "@accent"},
  "fader": {"style": "segmented", "segments": 24, "value_color": "@deck"},
  "meter": {"style": "segmented", "low_color": "#FFB347"},
  "roles": {"master": {"style": "analog"}}
}
```

#### `waveform`, `displays`, `typography`

Ces trois familles ne sont pas des commandes : leurs objets se tiennent à la racine du fichier, et
dans `zones.<zone>` comme les autres. Ils fusionnent champ par champ le long de `based_on`,
acceptent `"@native"` sur un champ et sur l'objet entier, et suivent la même cascade : l'objet, puis
son rôle, puis l'objet et les rôles de la zone. Une courbe est habillée pour sa platine où qu'elle
soit dessinée : la zone `waveform` vient d'abord, puis `deck`, puis `deck_a` ou `deck_b`.

Un habillage qui ne dit rien de ces familles garde le dessin de la version 1 au pixel près.

**`waveform`** — les deux grandes courbes. Rôles : `scrolling` (le morceau autour du point de
lecture) et `overview` (le morceau entier).

| Champ | Valeurs | Défaut |
|---|---|---|
| `style` | `filled`, `line`, `bars` | `filled` |
| `mirror` | `true` ou `false` : l'enveloppe réfléchie autour de la ligne du milieu | celle d'aujourd'hui |
| `color_mode` | `spectrum` (les trois bandes), `deck` (`@deck`), `monochrome` (`line_color`) | `spectrum` |
| `line_color` | peinture, pour `monochrome` | `@text` |
| `line_width` | 1 à 3 pt, pour `line` | 1,5 |
| `bar_width` | 1 à 6 pt, pour `bars` | 2 |
| `bar_gap` | 0 à 4 pt, pour `bars` | 1 |
| `background` | peinture, ou dégradé de deux peintures de haut en bas | la surface `screen` |
| `grid` | `none`, `beats` (un trait par temps), `bars` (seulement tous les quatre) | celle d'aujourd'hui (les temps, un trait plus fort tous les quatre) |
| `grid_color` | peinture | celle d'aujourd'hui |
| `grid_opacity` | 0 à 0,5 | celle d'aujourd'hui |
| `playhead_style` | `line`, `triangle`, `line_triangle` | `line` |
| `playhead_width` | 1 à 4 pt | celle d'aujourd'hui |
| `playhead_color` | peinture | celle d'aujourd'hui |
| `cue_color`, `loop_color` | peinture | celles d'aujourd'hui |
| `played_opacity`, `unplayed_opacity` | 0,15 à 1 : la partie déjà jouée et celle qui reste à jouer (`overview`) | celles d'aujourd'hui |

`bars` prend le minimum et le maximum de chaque colonne de `bar_width + bar_gap` points dans les
données déjà lues, pour qu'un transitoire ne se perde pas. L'ordre du dessin est le fond, la
grille, le signal, la boucle, le cue et les repères, la tête de lecture. Le cue, les repères, la
boucle et la tête de lecture changent de couleur ou de largeur, mais un habillage ne peut jamais les
cacher. La grille ne dessine que les temps du morceau, quand sa grille existe.

**`displays`** — l'écran d'une platine. Rôles : `time`, `bpm`, `key` et `title` : un rôle écrase la
famille pour ce qui lui appartient.

| Champ | Valeurs | Défaut |
|---|---|---|
| `style` | `flat`, `inset`, `lcd`, `crt` | celui d'aujourd'hui |
| `background` | peinture, ou dégradé de deux peintures | la surface `screen` |
| `border_color` | peinture | celui d'aujourd'hui |
| `padding` | 2 à 12 pt | celui d'aujourd'hui |
| `scanline_opacity` | 0 à 0,15 : des lignes statiques derrière le texte (`crt` vaut 0,08 par défaut) | 0 |
| `numeric_color` | peinture : le temps et le BPM | celle d'aujourd'hui |
| `inactive_color` | peinture : les segments éteints des chiffres | `numeric_color` à 12 % |
| `time_emphasis` | `normal`, `large` | `normal` |

`inset` dessine un bord intérieur sombre en haut. `lcd` est un fond mat et uni, sans halo. `crt` est
un fond sombre avec des lignes statiques, dessinées avec la même petite tuile et le même cache que
les surfaces. Les lignes restent derrière le texte.

**`typography`** — la typographie de la cabine. Elle n'a pas de rôle.

| Champ | Valeurs | Défaut |
|---|---|---|
| `family` | `default`, `rounded`, `monospaced`, `serif` | le `font` de la version 1 |
| `numeric_family` | `default`, `monospaced`, `digital` | celui d'aujourd'hui (`monospaced` pour le temps et le BPM) |
| `title_weight` | `regular`, `medium`, `semibold`, `bold`, `heavy` | celle d'aujourd'hui |
| `label_weight` | `regular`, `medium`, `semibold`, `bold` | celle d'aujourd'hui |
| `numeric_scale` | 0,85 à 1,5 : le temps et le BPM | 1 |
| `label_scale` | 0,85 à 1,3 | le `label_size` de la version 1 |
| `tracking` | −0,5 à 2 pt : libellés et titres | 0 |

`family` est la même propriété que le `font` de la version 1, et `label_scale` la même que
`label_size` ; chaque fichier est normalisé avant la fusion, et la forme version 2 gagne dans le
fichier. `numeric_family: "digital"` dessine le temps restant et le BPM de l'écran d'une platine en
chiffres à sept segments, en tracés vectoriels sans fichier de police : les chiffres, les deux
points, le point et le signe moins. Tout autre caractère retombe sur la police système à chasse
fixe. Un caractère fait 0,6 × la hauteur de large, pour que l'écran ne saute pas quand le temps
change, et les chiffres portent la même étiquette d'accessibilité que le texte qu'ils remplacent.
Les segments éteints prennent `inactive_color`. `title_weight` s'applique au titre du morceau de
l'écran d'une platine et au titre « Mixage » ; `label_weight` et `tracking` aux petits libellés
sous les commandes. Les autres textes de la cabine gardent la famille de l'habillage et les
graisses d'aujourd'hui.

```json
"waveform": {"style": "line", "mirror": true, "color_mode": "deck",
             "grid": "none", "playhead_style": "line_triangle"},
"displays": {"style": "inset", "numeric_color": "#FFB347", "time_emphasis": "normal"},
"typography": {"family": "monospaced", "numeric_family": "digital",
               "label_weight": "semibold", "tracking": 0}
```

#### Dégradés à arrêts

Partout où un remplissage accepte une liste de deux couleurs, il accepte aussi un objet avec des
`stops` et un `angle` facultatif :

```json
"fill": {"stops": [["#101827", 0], ["#344B66", 0.6], ["@deck", 1]], "angle": 90}
```

`stops` tient de 2 à 6 paires d'une peinture (une couleur ou un jeton) et d'une position de 0 à 1 ;
les positions ne reculent pas. Le premier arrêt n'a pas besoin d'être à 0 ni le dernier à 1.
L'`angle` va de 0 à 360 degrés : 0 dessine de gauche à droite, 90 de haut en bas. La liste de deux
couleurs reste le cas de haut en bas. Surfaces, boutons, potentiomètres, faders, disques, courbes
et écrans le dessinent tous de la même façon.

#### `library`

Les tables de la bibliothèque : la liste des morceaux de la cabine et les files d'attente à côté
des platines. Elle se tient à la racine et dans `zones.library` ; la zone gagne, champ par champ.
Les champs sont résolus une fois, quand l'habillage est chargé.

| Champ | Valeurs | Défaut |
|---|---|---|
| `row_height` | 0,85 à 1,4 : échelle de la hauteur d'une ligne | 1 |
| `row_fill` | peinture : la ligne normale | celle d'aujourd'hui |
| `row_alternate` | peinture : une ligne sur deux | celle d'aujourd'hui |
| `row_corner` | 0 à 10 pt | celui d'aujourd'hui |
| `selection_fill` | peinture ou dégradé : les lignes choisies ou marquées | celui d'aujourd'hui |
| `selection_text` | peinture : le texte de ces lignes | celui d'aujourd'hui |
| `separator` | `none`, `line` | celui d'aujourd'hui (aucun) |
| `separator_color` | peinture | `@dim` |
| `header_fill` | peinture : l'en-tête de la table et d'une file | celui d'aujourd'hui |
| `header_text` | peinture | celui d'aujourd'hui |
| `text` | peinture : les titres | le `text` de l'habillage |
| `secondary_text` | peinture : artiste, album et nombres | le `dim` de l'habillage |

#### `zones`

`zones.<zone>` peut tenir `surfaces`, `controls`, `waveform`, `displays`, `typography` et
`library`, avec les mêmes formes que les objets globaux (rôles compris). Les zones sont `deck`,
`deck_a`, `deck_b`, `mixer`, `waveform`, `library`, `toolbar` et `transition`. Une zone écrase les
objets globaux champ par champ ; `deck_a` et `deck_b` écrasent `deck`. Les zones agissent sur
`surfaces.panel`, `surfaces.screen`, chaque famille de commandes, et les familles waveform, displays,
typography et library : un habillage peut mettre les platines en métal brossé, la table en carbone,
la bibliothèque à plat, les potentiomètres et disques de chaque platine différents, et la courbe et
l'écran de chaque platine différents, depuis son seul fichier.

```json
"zones": {
  "deck":  {"surfaces": {"panel": {"texture": "brushed", "texture_opacity": 0.14}}},
  "mixer": {"surfaces": {"panel": {"texture": "carbon", "border_color": "@accent"}}}
}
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

#### `layout.gap`, `layout.wave_height`, `layout.platter_scale`, `layout.library_fraction`

Ces quatre mesures sont des souhaits. Le plan de la cabine regarde la fenêtre, réduit un souhait
qui ne tiendrait pas, et ne coupe ni ne superpose jamais une commande.

| Champ | Valeurs | Effet |
|---|---|---|
| `gap` | 0,6 à 1,6 | échelle des écarts entre les plaques et entre les commandes d'une rangée |
| `wave_height` | 0,7 à 1,6 | échelle de la hauteur des courbes défilantes |
| `platter_scale` | 0,7 à 1,15 | échelle des disques |
| `library_fraction` | 0,2 à 0,6 | part de la hauteur de la fenêtre donnée au bas (la bibliothèque) |

```json
"layout": {"gap": 1.2, "wave_height": 1.3, "platter_scale": 1.1, "library_fraction": 0.35}
```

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
  Aspect le dit.
- Un dégradé est une liste de **deux** couleurs exactement, ou un objet de **2 à 6** arrêts et
  d'un angle de 0 à 360 degrés.
- `corner` va de 0 à 28, `button_corner` de 0 à 16, `glow` de 0 à 1, `control_scale` et
  `label_size` de 0,85 à 1,3.
- Surfaces : `corner` de 0 à 28, `chamfer` de 0 à 12, `border_width` de 0 à 3,
  `inner_border_width` de 0 à 2, `relief` de 0 à 1, `texture_opacity` de 0 à 0,25,
  `texture_scale` de 0,5 à 3, `texture_angle` de 0 à 359.
- Boutons : `chamfer` de 0 à 12, `corner` de 0 à 16, `border_width` de 0 à 3, `icon_scale` de
  0,85 à 1,25 ; le `glow` et l'`opacity` d'un état de 0 à 1.
- Potentiomètres : `ticks` de 0 à 24, `tick_length` de 1 à 6, `mark_width` de 1 à 4,
  `arc_width` de 1 à 6.
- Curseurs : `track_width` de 2 à 12, `segments` de 4 à 40, `segment_gap` de 0 à 3.
- Disques : `rim_width` de 2 à 18, `rim_ticks` de 0 à 72, `groove_count` de 0 à 32,
  `marker_size` de 2 à 10, `center_fraction` de 0,20 à 0,65.
- Vumètres : `segments` de 8 à 48, `segment_gap` de 0 à 3, `needle_width` de 1 à 3.
- Courbes : `line_width` de 1 à 3, `bar_width` de 1 à 6, `bar_gap` de 0 à 4, `grid_opacity` de 0
  à 0,5, `playhead_width` de 1 à 4, `played_opacity` et `unplayed_opacity` de 0,15 à 1.
- Écrans : `padding` de 2 à 12, `scanline_opacity` de 0 à 0,15.
- Typographie : `numeric_scale` de 0,85 à 1,5, `label_scale` de 0,85 à 1,3, `tracking` de −0,5 à 2.
- Bibliothèque : `row_height` de 0,85 à 1,4, `row_corner` de 0 à 10.
- Mesures de disposition : `gap` de 0,6 à 1,6, `wave_height` de 0,7 à 1,6, `platter_scale` de
  0,7 à 1,15, `library_fraction` de 0,2 à 0,6.
- Un `fill`, comme tout dégradé, est une peinture, exactement deux peintures (haut, puis bas), ou
  un objet de 2 à 6 arrêts avec un angle.
- Au chargement, deux couleurs résolues dont le contraste est sous 3:1 donnent un avertissement,
  jamais une erreur : le texte de l'habillage sur son panneau, le texte d'écran sur son écran, le
  texte d'un bouton sur son fond pour `normal` et `active` (fonds unis seulement), et le `text` de
  la bibliothèque sur son `row_fill` quand les deux sont posés. Le message dit **Hard to read: text
  on panel (contrast 1.4, 3 wanted).** avec les deux chemins JSON.
- Les champs inconnus sont ignorés, et la tuile le dit — **Not understood, ignored** — avec leurs
  noms : un fichier écrit pour une version plus récente reste lisible par celle-ci.
- Un champ écrit pour une version plus récente est conservé et nommé sur la tuile : **Pas encore
  dessiné par cette version**. C'est le cas d'un objet `states` sur un potentiomètre, un curseur, un
  disque ou un vumètre.
- L'état `focused` d'un bouton est conservé, mais aucun bouton n'affiche d'anneau de focus : la
  tuile dit **Pas dessiné : TuneMender n'affiche aucun anneau de focus.** Ce n'est jamais une
  erreur.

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
  **Ce nom est réservé par l’application.** Ces trois-là sont dessinés dans le code et ne
  peuvent pas être remplacés.
- Un habillage peut être fondé sur un autre fichier du dossier, tant que la chaîne aboutit à un
  habillage dessiné dans le code : une base absente, un fichier fondé sur lui-même ou un cycle
  entre fichiers ne peuvent pas être lus, et l'erreur nomme les fichiers.
- Si le fichier choisi disparaît, la cabine revient à Boîte de nuit sans message bloquant. Remettez le
  fichier et choisissez-le de nouveau quand vous le voulez.
- **Dupliquer cet habillage…** écrit un `<nom> copie.tmskin` complet et le choisit.
- **Importer…** copie un `.tmskin` dans le dossier. Un fichier du même nom est remplacé après
  confirmation. Un `.tmskin` déposé sur la fenêtre de TuneMender est importé de la même façon.
- Le menu d'un habillage du dossier offre **Afficher dans le Finder**, **Dupliquer** et
  **Supprimer** (son fichier va à la corbeille, après confirmation). Si c'était l'habillage choisi,
  la cabine revient à Boîte de nuit. Les fichiers fournis sont des fichiers comme les autres : ils
  peuvent être changés, dupliqués et supprimés.
- **Rétablir les habillages fournis** remet les fichiers fournis dans le dossier. Si des fichiers du
  dossier diffèrent de ceux fournis, une confirmation d'abord : **Remplacer** réécrit tous les
  fichiers fournis ; **Garder les miens** ne restaure que les manquants.

## Exemples à lire

Les onze habillages fournis sous forme de fichiers sont dans [`Skins`](../Skins/) à la racine du
dépôt. Chacun est complet — tous les champs sont écrits — et installé dans votre dossier : c'est le
meilleur point de départ, dupliquez-en un et modifiez la copie.

- [`neon.tmskin`](../Skins/neon.tmskin) : violet et menthe saturés, arrondi et lumineux.
- [`sorbet.tmskin`](../Skins/sorbet.tmskin) : une cabine claire et douce.
- [`terminal.tmskin`](../Skins/terminal.tmskin) : phosphore vert sur noir, à chasse fixe.
- [`hifi.tmskin`](../Skins/hifi.tmskin) : rectangulaire, brossé et biseauté, avec des potentiomètres vintage et un vumètre maître analogique.
- [`grand-prix.tmskin`](../Skins/grand-prix.tmskin) : chanfreiné, carbone et quadrillé, avec des potentiomètres segmentés et des disques jog.
- [`nordic.tmskin`](../Skins/nordic.tmskin) : bouleau pâle et blanc cassé, plat et très arrondi, avec de larges écarts, des potentiomètres plats, des curseurs en barre et des courbes `line`.
- [`cargo.tmskin`](../Skins/cargo.tmskin) : une console de pont de fret, plaques rectangulaires à bords épais et vis, ambre et vert pâle, écrans `crt` et disques mécaniques.
- [`verre.tmskin`](../Skins/verre.tmskin) : verre, très arrondi, dégradés à plusieurs arrêts et bords pâles, potentiomètres en anneau, têtes de curseur rondes et disques jog.
- [`industrial.tmskin`](../Skins/industrial.tmskin) : un panneau de machine lourde en acier brossé, doubles biseaux et vis, jaune de danger, potentiomètres `pointer` et disques mécaniques.
- [`mp3-1999.tmskin`](../Skins/mp3-1999.tmskin) : un petit lecteur logiciel de la fin des années 1990, métal sombre, chiffres verts sur `lcd`, lignes de bibliothèque compactes.
- [`studio-pro.tmskin`](../Skins/studio-pro.tmskin) : une console de mastering sobre, charbon et gris neutre, potentiomètres vintage, vumètre maître analogique et écrans `inset`.

Les deux plus anciens fichiers de version 2 sont décrits plus en détail : `hifi` est rectangulaire,
brossé et biseauté, avec un Play rond, un Cue carré, des potentiomètres
vintage, des têtes de curseur rectangulaires, un disque à large bord brossé et un vumètre maître
analogique ; son temps et son BPM sont des chiffres à sept segments ambre sur un écran `inset`,
par-dessus des courbes `line` symétriques à la couleur de la platine, sans grille, et une tête de
lecture `line_triangle`. `grand-prix` est chanfreiné, carbone et quadrillé, avec des potentiomètres
et des curseurs segmentés, des disques jog, des pads lumineux, des états pressed et hover, et une
peinture de bord différente pour chaque platine par `zones.deck_a` et `zones.deck_b` ; sa courbe
`bars` suit la grille des temps, son écran `lcd` a un temps `large`, et ses chiffres à chasse fixe
sont réglés à 1,25 avec un `tracking` plus large sur les libellés.

Deux habillages complets sont dans [`docs/examples`](examples) :

- [`daylight.tmskin`](examples/daylight.tmskin) : une cabine claire, des boutons plats, un
  potentiomètre en anneau et un curseur en barre, fondée sur Sorbet.
- [`low-table.tmskin`](examples/low-table.tmskin) : la table en bande sous les deux platines, pas
  de disque, les courbes sous les platines, fondée sur Boîte de nuit.

## Le schéma JSON et le tableau de couverture

Tout le format est décrit par un schéma JSON, [tmskin.schema.json](tmskin.schema.json), écrit pour
Draft 2020-12 : chaque clé, famille, rôle, zone et état, avec son type, ses valeurs permises et son
intervalle. Pour que votre éditeur vérifie un habillage pendant que vous l'écrivez, mettez cette
ligne dans le fichier :

```json
"$schema": "../docs/tmskin.schema.json"
```

Le chemin ne sert qu'à l'éditeur ; ajustez-le si le fichier est ailleurs. TuneMender lit la clé
`$schema` et l'ignore sans avertissement. Les clés inconnues de premier niveau restent permises par
le schéma, parce que TuneMender les traite comme des avertissements, jamais comme des erreurs.

[skins-coverage.md](skins-coverage.md) liste chaque champ du format, l'endroit où il est dessiné
dans l'application et le test qui le couvre ; il nomme honnêtement les champs sans dessin ou sans
test.

Copiez l'un ou l'autre exemple dans votre dossier des habillages et choisissez-le. Le guide anglais
est [skins.md](skins.md).
