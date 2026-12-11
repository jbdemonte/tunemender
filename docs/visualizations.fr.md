# Écrire une visualisation pour TuneMender

Une visualisation est un petit fichier texte. TuneMender en fournit cent quarante et une, et
elles sont faites exactement comme celle que vous allez écrire : rien ici n'est réservé à l'app.

Vous n'avez pas besoin d'avoir déjà écrit une ligne de code graphique. Suivez « Votre première
visualisation » et vous aurez quelque chose qui bouge à l'écran en dix minutes.

## En deux minutes

- **Ce que c'est.** Un fichier texte dont le nom finit par `.tmviz`. Il contient quelques lignes
  d'en-tête et une fonction, `scene`, qui répond à une seule question : *de quelle couleur est ce
  point de l'image ?* La carte graphique pose cette question pour chaque point, soixante fois par
  seconde.
- **Où le mettre.** Dans l'unique dossier des visualisations. Ouvrez-le depuis
  **Réglages › Visualisations › Ouvrir le dossier des visualisations**. C'est
  `~/Library/Application Support/TuneMender/Visualizations`. Les visualisations fournies avec
  TuneMender y sont installées au premier lancement de l'application ; ce que contient ce dossier
  est ce que les Réglages proposent, et rien n'est lu ailleurs.
- **Les visualisations fournies sont des fichiers ordinaires.** Elles peuvent être changées,
  dupliquées et supprimées comme les autres. **Restore the supplied visualizations** dans les
  Réglages les remet en place : si certaines diffèrent du contenu fourni, une confirmation
  d'abord, **Replace** écrase celles que vous avez changées et **Keep mine** ne restaure que les
  manquantes.
- **Les visualisations qu'on vous a données.** Déposez les fichiers `.tmviz`, ou un `.zip` qui en
  contient, sur la fenêtre de TuneMender. Chacune joue avec la musique avant tout ajout : décochez
  celles dont vous ne voulez pas (les flèches au coin d'une image la montrent en grand, une visualisation à la fois), puis **Ajouter** copie les autres dans le dossier. Une visualisation qui porte le nom d'une
  visualisation que vous avez déjà la remplace, sauf si vous changez son nom sur place : elle est alors
  ajoutée à côté, dans un fichier au nouveau nom. Les majuscules ne font pas une autre visualisation :
  `Bars.tmviz` prend la place de `bars.tmviz`. Ni ce qu'un navigateur ajoute à un second
  téléchargement : `bars (1).tmviz` est `bars.tmviz`, en plus récent. Une visualisation déposée qui dit
  le même nom du même auteur qu'une visualisation que vous avez prend aussi sa place, quel que soit le
  nom de son fichier. Dans le choix des visualisations, le **?** qui apparaît sur une visualisation
  sous le pointeur ouvre sa fiche : qui l'a faite, sa version, sa date, sa licence, ce qu'elle
  embarque, et des boutons pour enregistrer une copie de son fichier, l'afficher dans le Finder
  ou, pour une visualisation du dossier, la supprimer (son fichier part à la corbeille). Le menu
  d'une visualisation dans les Réglages fait de même. Celle que la
  carte graphique refuse est montrée avec son erreur et laissée de côté. Un dépôt apporte au
  plus 96 Mo de visualisations : ce qui dépasse est laissé de côté, et c'est dit.
- **Comment il apparaît.** Dès que le fichier est dans le dossier, il apparaît dans les Réglages
  et dans le choix des visualisations (touche `S` en plein écran). À chaque enregistrement il est relu :
  gardez TuneMender en plein écran d'un côté, votre éditeur de l'autre, et regardez-le changer.
- **Ce qu'il peut faire.** Dessiner. Il reçoit la musique (niveaux, spectre, signal, battement),
  le temps, la pochette du morceau, les images qu'il embarque dans son propre fichier et, s'il
  le demande, l'image qu'il a dessinée juste avant.
- **Ce qu'il ne peut pas faire.** Tout le reste. Une visualisation tourne sur la carte graphique : elle
  ne peut ni lire ni écrire un fichier, ni aller sur le réseau, ni lancer un programme. Une visualisation
  qu'on vous a envoyée n'a aucun accès à votre musique ni à vos fichiers. Ce qu'elle peut faire,
  c'est trop demander à la carte graphique : TuneMender borne ce qu'une visualisation embarque, dessine
  plus petit une visualisation lente, puis l'écarte.

N'importe quel éditeur de texte convient : TextEdit (en texte brut : **Format › Convertir au
format Texte**), BBEdit, Visual Studio Code…

## Votre première visualisation

Lancez d'abord un morceau dans TuneMender : sans musique, il n'y a rien à quoi réagir.

### Étape 1 : un fichier qui montre quelque chose

1. Ouvrez **Réglages › Visualisations** et cliquez sur **Ouvrir le dossier des visualisations**.
2. Dans ce dossier, créez un fichier nommé `hello.tmviz`.
3. Collez-y ceci et enregistrez :

```tmviz
// tmviz 1
// name: Hello

float4 scene(Scene s, float2 uv) {
    return float4(uv.x, uv.y, 0.5, 1.0);
}
```

4. Dans TuneMender, appuyez sur `F` pour le plein écran, puis sur `S`, et choisissez **Hello**.

![Étape 1 : un dégradé](images/hello-1.jpg)

Ce que vous avez écrit :

- `// tmviz 1` dit que ce fichier suit la version 1 du format. Ce doit être la première ligne.
- `// name: Hello` est le nom affiché dans TuneMender.
- `scene` rend une couleur sous la forme de quatre nombres entre 0 et 1 : rouge, vert, bleu, et
  un quatrième que vous laissez à `1.0`.
- `uv` est l'endroit où se trouve le point : `uv.x` va de 0 à gauche à 1 à droite, `uv.y` de 0
  en bas à 1 en haut. Il y a donc plus de rouge à droite et plus de vert en haut.

### Étape 2 : le faire bouger

Tout ce qui concerne la musique et le temps est dans `s`. Remplacez la fonction par :

```tmviz
// tmviz 1
// name: Hello

float4 scene(Scene s, float2 uv) {
    float pulse = 0.5 + 0.5 * sin(s.time);
    return float4(uv.x * pulse, uv.y, 0.5, 1.0);
}
```

Enregistrez. Le rouge respire maintenant : `s.time` est le nombre de secondes depuis que la
visualisation joue, et `sin` oscille entre -1 et 1, donc `pulse` oscille entre 0 et 1.

![Étape 2 : le rouge respire](images/hello-2.jpg)

### Étape 3 : le faire suivre la musique

```tmviz
// tmviz 1
// name: Hello

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv);
    float radius = 0.3 + 0.4 * s.bass;
    float disc = smoothstep(radius, radius - 0.02, length(p));
    float3 colour = hue(s.time * 0.05);
    return float4(colour * disc, 1.0);
}
```

Un disque pulse maintenant avec les basses.

![Étape 3 : un disque qui suit les basses](images/hello-3.jpg)

- `centered(s, uv)` donne le même point avec l'origine au milieu de l'image et des unités
  carrées, pour qu'un cercle reste rond dans une fenêtre large.
- `s.bass` est le niveau des basses fréquences, de 0 à 1.
- `length(p)` est la distance au centre. `smoothstep(a, b, x)` passe en douceur de 0 à 1 quand
  `x` va de `a` à `b` : ici il vaut 1 dans le disque et 0 dehors, avec un bord doux. `a` peut
  être le plus grand des deux, comme ici : TuneMender fait que cela marche pareil sur tous les Mac.
- `hue(h)` est une couleur de l'arc-en-ciel.

### Étape 4 : dessiner le spectre

```tmviz
// tmviz 1
// name: Hello

float4 scene(Scene s, float2 uv) {
    float columns = 48.0;
    float middle = (floor(uv.x * columns) + 0.5) / columns;
    float bar = step(uv.y, spectrum(s, middle)) * step(0.2, fract(uv.x * columns));
    float3 colour = mix(float3(0.1, 0.4, 1.0), float3(1.0, 0.2, 0.6), uv.y);
    return float4(colour * bar, 1.0);
}
```

`spectrum(s, x)` est la force de la musique à chaque fréquence : les graves en `x = 0`, les
aigus en `x = 1`. Les deux premières lignes découpent la largeur en 48 colonnes et trouvent le
milieu de celle où se trouve le point. `step(uv.y, …)` vaut 1 quand le point est sous le niveau
de sa colonne, 0 au-dessus ; le second `step` laisse un vide entre deux barres. `mix` va d'un
bleu en bas à un rose en haut.

![Étape 4 : le spectre](images/hello-4.jpg)

Vous venez d'écrire un analyseur de spectre en cinq lignes. Le reste de ce guide est la liste
de ce que vous pouvez lire, et des recettes à copier.

## L'en-tête

L'en-tête est la suite de lignes `//` en haut du fichier, avant la première ligne de code.

| Ligne | Obligatoire | Sens |
|---|---|---|
| `// tmviz 1` | oui, première ligne | La version du format. Ce guide décrit la version 1. |
| `// name: …` | oui | Le nom affiché dans TuneMender. |
| `// author: …` | non | Qui l'a faite ; affiché sous le nom. |
| `// about: …` | non | Une phrase affichée dans les Réglages. |
| `// version: …` | non | La version de votre visualisation, numérotée à votre façon : `1.0`, `2.3-beta`. Affichée à côté de l'auteur. |
| `// date: …` | non | Le jour de cette version ; `2026-12-07` se trie bien et se lit partout pareil. |
| `// url: …` | non | Une page sur la visualisation ou sur vous. Seule une adresse en `https://` ou `http://` est affichée, sous forme de lien. |
| `// license: …` | non | Les conditions de partage, en quelques mots : `CC BY 4.0`, `MIT`, `Tous droits réservés`. |
| `// feedback: true` | non | Donne à la visualisation l'image qu'elle a dessinée juste avant, par `previous`. |

Le nom du fichier est l'identité de la visualisation, pas le nom affiché : `bars.tmviz` est la
visualisation `bars`, quoi que dise sa ligne `// name:`. Il n'y a qu'un dossier, donc deux fichiers
ne peuvent pas porter le même nom : en ajouter un sous le nom d'une visualisation en place la
remplace. Un fichier fourni que vous laissez intact est marqué **Supplied** ; dès que vous le
changez, il est à vous et marqué **Added**. Vous pouvez aussi passer par **Dupliquer pour
modifier** dans les Réglages pour partir de n'importe quelle visualisation sous un nouveau nom.

Après l'en-tête vient le code. Il doit contenir cette fonction, exactement :

```c
float4 scene(Scene s, float2 uv) { … }
```

Vous pouvez écrire d'autres fonctions au-dessus et les appeler depuis `scene` ; faites-les
commencer par `static`.

## Ce qu'une visualisation reçoit

### Les coordonnées

`uv` est la position du point à colorer.

```
(0, 1) ───────────── (1, 1)          centered(s, uv) :
   │                    │
   │        uv          │            (-aspect, 1) ──── (aspect, 1)
   │                    │                  │     (0, 0)     │
(0, 0) ───────────── (1, 0)          (-aspect, -1) ─── (aspect, -1)
```

`uv` s'étire avec la fenêtre : un cercle dessiné avec lui devient un ovale dans une fenêtre
large. `centered(s, uv)` met l'origine au milieu et garde des unités carrées : `y` va de -1 à 1,
`x` de `-s.aspect` à `s.aspect`.

### Les nombres : les champs de `s`

| Champ | Type | Intervalle | Ce que c'est |
|---|---|---|---|
| `s.time` | `float` | 0 et plus | Secondes depuis que la visualisation joue. S'arrête quand la musique est en pause. |
| `s.resolution` | `float2` | pixels | Largeur et hauteur de l'image dessinée : les pixels que la carte graphique remplit vraiment, moins nombreux que ceux de l'écran quand la fenêtre est grande ou la visualisation lente. |
| `s.aspect` | `float` | environ 1,3 à 2,4 | La largeur divisée par la hauteur. |
| `s.position` | `float` | 0 à `s.duration` | Où en est le morceau, en secondes. |
| `s.duration` | `float` | secondes | Durée du morceau. |
| `s.playing` | `float` | 0 ou 1 | 1 quand la musique joue, 0 en pause. |
| `s.level` | `float` | 0 à 1 | La force de la musique à cet instant, lissée. |
| `s.bass` | `float` | 0 à 1 | Niveau du tiers grave du spectre (grosse caisse, basse). |
| `s.mid` | `float` | 0 à 1 | Niveau du tiers médium (voix, guitares). |
| `s.treble` | `float` | 0 à 1 | Niveau du tiers aigu (cymbales, air). |
| `s.beat` | `float` | 0 à 1 | Saute à 1 à chaque attaque des basses, puis retombe à 0 en une fraction de seconde. |
| `s.flow` | `float` | 0 et plus | Une horloge qui tourne vite quand la musique est forte et lentement quand elle est douce. À utiliser à la place de `s.time` pour avancer *avec* la musique. |
| `s.delta` | `float` | 0 à 0,1 | Secondes écoulées depuis l'image d'avant : environ 0,017 sur la plupart des écrans, moitié moins sur un écran rapide. 0 pendant la pause. À utiliser pour tout ce qui doit durer pareil sur tous les écrans. |
| `s.left`, `s.right` | `float` | 0 à 1 | Le niveau de chacun des deux canaux, lissé comme `s.level`. Le même des deux côtés pour un morceau en mono. |
| `s.peakLeft`, `s.peakRight` | `float` | 0 à 1 | La crête de chaque canal : elle monte aussitôt au plus fort entendu, puis redescend lentement (une seconde et demie de 1 à 0). Le voyant au-dessus d'un vumètre. |

Quand la musique est en pause, tous les niveaux retombent à 0, `s.time` et `s.flow`
s'arrêtent et `s.delta` vaut 0.

Pourquoi `s.flow` ? Multiplier une vitesse par `s.level` fait sauter l'image d'avant en
arrière. Une position ne doit que croître : `s.flow` est cette position, déjà additionnée pour
vous.

### Les fonctions

| Fonction | Rend | Ce que c'est |
|---|---|---|
| `spectrum(s, x)` | `float`, 0 à 1 | Niveau des fréquences en `x` : 0 pour les graves (40 Hz), 1 pour les aigus (16 kHz). Monte d'un coup, redescend en douceur. |
| `peak(s, x)` | `float`, 0 à 1 | La même chose, avec des crêtes qui tiennent un instant puis retombent : le petit chapeau au-dessus d'une barre. |
| `wave(s, x)` | `float2`, -1 à 1 | Le signal joué, environ 23 ms le long de `x` de 0 à 1. `.x` est le canal gauche, `.y` le droit. |
| `curve(s, x)` | `float2`, -1 à 1 | Le même signal, débarrassé de ses aspérités : une ligne souple là où `wave` donne une ligne hérissée. |
| `history(s, x, age)` | `float`, 0 à 1 | Le spectre du passé récent : `age` 0 est maintenant, `age` 1 il y a environ quatre secondes. |
| `cover(s, uv)` | `float4` | La pochette du morceau en `uv` (0 à 1). Son quatrième nombre (`.a`) vaut 0 hors de la pochette ou quand le morceau n'en a pas. |
| `image(s, n, uv)` | `float4` | L'image numéro `n` que la visualisation embarque (0 pour la première, ou la constante à son nom, `IMG_plate`) en `uv` (0 à 1). Son quatrième nombre dit à quel point l'image est opaque à cet endroit ; 0 hors de l'image, ou s'il n'y a pas d'image de ce numéro. Voir [Images](#les-images-embarquées-dans-une-visualisation). |
| `imageAspect(s, n)` | `float` | La largeur de cette image divisée par sa hauteur ; 1 s'il n'y a pas d'image de ce numéro. |
| `title(s, uv)` | `float`, 0 à 1 | Le titre du morceau, écrit à la main : la quantité d'encre en `uv`. `uv` va de 0 à 1 sur une bande huit fois plus large que haute, l'écriture au milieu ; 0 en dehors ou quand rien ne joue. |
| `artist(s, uv)` | `float`, 0 à 1 | Le nom de l'interprète, écrit de la même façon sur une bande de même forme. |
| `nameplate(s, uv)` | `float`, 0 à 1 | Le titre du morceau en capitales d'imprimerie, grasses et penchées, comme sur la façade d'un appareil ; sur une bande de même forme. |
| `previous(s, uv)` | `float4` | Ce que la visualisation a dessiné à l'image d'avant, en `uv`. Demande `// feedback: true`. |
| `centered(s, uv)` | `float2` | `uv` avec l'origine au milieu et des unités carrées. |
| `hue(h)` | `float3` | Une couleur de l'arc-en-ciel : 0 rouge, 0,33 vert, 0,66 bleu, 1 rouge de nouveau. |
| `glow(distance, width)` | `float`, 0 à 1 | La luminosité d'un point à cette distance d'un trait de cette largeur : un cœur plein, puis un halo qui s'éteint. Les traits dessinés avec semblent éclairés plutôt que découpés. |

Trois lignes pour chacune :

```c
float low = spectrum(s, 0.05);             // la grosse caisse
float cap = peak(s, uv.x);                 // le chapeau qui retombe
float2 signal = wave(s, uv.x);             // signal.x à gauche, signal.y à droite
float2 supple = curve(s, uv.x);            // le même, lissé
float before = history(s, uv.x, 0.5);      // le spectre d'il y a deux secondes
float4 picture = cover(s, uv);             // picture.a vaut 0 sans pochette
float3 old = previous(s, uv).rgb;          // l'image d'avant
float2 p = centered(s, uv);                // origine au milieu
float3 colour = hue(0.6);                  // un bleu
float line = glow(abs(uv.y - 0.5), 0.01);  // un trait horizontal lumineux
```

### Ce que vous rendez

`float4(rouge, vert, bleu, 1.0)`, chacun entre 0 et 1. Les valeurs au-dessus de 1 sont admises
et simplement affichées comme 1. Le quatrième nombre n'est jamais affiché, mais il est gardé et
revient dans `previous(s, uv).a` : une visualisation avec retour d'image peut s'en servir pour retenir
un nombre par point (la visualisation fournie *Fire* y garde sa chaleur).

Ce que donne `previous` part de zéro partout, opacité comprise, quand la visualisation arrive, et de
nouveau chaque fois que la taille à laquelle elle est dessinée change : fenêtre redimensionnée,
ou visualisation lente dessinée plus petit. Un changement de morceau ne le vide pas. Il garde ce que
vous avez rendu tel quel, nombres au-dessus de 1 et sous 0 compris (16 bits par canal) :
atténuez-le, sinon il s'accumule.

## Le langage en une page

Les visualisations sont écrites en Metal Shading Language, un petit dialecte du C++. Il en faut très
peu.

**Les types.** `float` (un nombre), `float2`, `float3`, `float4` (deux, trois, quatre nombres),
`int`, `bool`. Écrivez les nombres avec un point décimal : `1.0`, pas `1`.

```c
float2 p = float2(0.5, 0.2);
float3 colour = float3(1.0, 0.5, 0.0);
float red = colour.r;          // aussi .g .b, ou .x .y .z
float2 flat = colour.rg;       // deux à la fois
float3 dim = colour * 0.5;     // le calcul s'applique à chaque nombre
```

**Les fonctions qui servent tout le temps.**

| Fonction | Ce qu'elle fait |
|---|---|
| `sin(x)`, `cos(x)` | Des vagues entre -1 et 1. |
| `abs(x)`, `min(a, b)`, `max(a, b)` | Comme en arithmétique. |
| `clamp(x, a, b)` | `x`, gardé entre `a` et `b`. |
| `fract(x)` | La partie après la virgule : répète un motif. |
| `floor(x)` | L'entier juste en dessous de `x` : découpe l'espace en cases. |
| `mix(a, b, t)` | Va de `a` à `b` quand `t` va de 0 à 1. |
| `step(edge, x)` | 0 quand `x` est sous `edge`, 1 sinon : un bord net. |
| `smoothstep(a, b, x)` | Passe en douceur de 0 à 1 quand `x` va de `a` à `b` : un bord doux. |
| `length(p)`, `distance(a, b)` | Des distances. |
| `atan2(y, x)` | L'angle d'un point, de -π à π. |
| `pow(x, n)`, `sqrt(x)`, `exp(x)` | Des puissances. |

**Le contrôle.** `if`, `else`, et des boucles `for` au nombre de tours fixe :

```c
for (int i = 0; i < 16; i++) { … }
```

Gardez les boucles courtes : toute la fonction tourne pour chaque point de l'image.

**Vos propres fonctions et constantes** se placent au-dessus de `scene` :

```c
constant float TAU = 6.2831853;

static float ring(float2 p, float radius) {
    return smoothstep(0.02, 0.0, abs(length(p) - radius));
}
```

**Vous venez de Shadertoy ou de GLSL ?**

| GLSL / Shadertoy | Ici |
|---|---|
| `vec2`, `vec3`, `vec4` | `float2`, `float3`, `float4` |
| `mat2` | `float2x2` |
| `mod(a, b)` | `fmod(a, b)` quand `a` n'est jamais négatif et `b` est positif ; sinon `a - b * floor(a / b)`, qui est ce que fait `mod` (`fmod` garde le signe de `a`) |
| `atan(y, x)` | `atan2(y, x)` |
| `void mainImage(out vec4 c, in vec2 fragCoord)` | `float4 scene(Scene s, float2 uv)`, et on rend la couleur par `return` |
| `fragCoord` | `uv * s.resolution` |
| `iResolution.xy` | `s.resolution` |
| `iTime` | `s.time` |
| `texture(iChannel0, uv)` pour le son | `spectrum(s, x)` et `wave(s, x)` |
| un second tampon pour le retour d'image | `// feedback: true` et `previous(s, uv)` |
| `const float X = …;` en haut du fichier | `constant float X = …;` |

**Les noms à ne pas prendre.** Le langage a déjà des fonctions appelées `step`, `round`, `sign`,
`length`, `mix`, `clamp`, `fract`, `min`, `max`, `abs` et d'autres, et des types appelés `half`,
`sampler`, `texture` : une variable de ce nom les cache, et l'erreur apparaît des lignes plus
loin. `metal`, `kernel`, `thread`, `vertex` et `fragment` appartiennent aussi au langage.
Les fonctions du tableau ci-dessus (`spectrum`, `cover`, `image`…), `Scene`, `scene`, et tout
nom qui commence par `tm_` ou `IMG_` appartiennent à TuneMender.

## Recettes

Chacune est une visualisation complète : collez-la dans un fichier `.tmviz` et elle marche.

### Des barres

```tmviz
// tmviz 1
// name: Recipe - bars

float4 scene(Scene s, float2 uv) {
    float columns = 32.0;
    float middle = (floor(uv.x * columns) + 0.5) / columns;
    float bar = step(uv.y, spectrum(s, middle));
    float cap = step(abs(uv.y - peak(s, middle)), 0.004);
    float gap = step(0.15, fract(uv.x * columns));
    return float4((hue(middle * 0.7) * bar + float3(cap)) * gap, 1.0);
}
```

### Autour d'un cercle

Transformez une position en un angle et une distance, et servez-vous de l'angle là où vous
utilisiez `uv.x`.

```tmviz
// tmviz 1
// name: Recipe - circle

constant float TAU = 6.2831853;

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv);
    float around = atan2(p.y, p.x) / TAU + 0.5;      // de 0 à 1 autour du cercle
    float mirrored = abs(around - 0.5) * 2.0;        // pareil des deux côtés
    float radius = 0.4 + 0.4 * spectrum(s, mirrored);
    float ring = smoothstep(0.03, 0.0, abs(length(p) - radius));
    return float4(hue(mirrored * 0.5) * ring, 1.0);
}
```

### Une traînée

Lisez l'image d'avant, un peu assombrie, et dessinez par-dessus.

```tmviz
// tmviz 1
// name: Recipe - trail
// feedback: true

float4 scene(Scene s, float2 uv) {
    float2 from = (uv - 0.5) * 0.99 + 0.5;           // s'éloigner du centre
    float3 trail = previous(s, from).rgb * 0.94;     // et s'estomper

    float y = 0.5 + curve(s, uv.x).x * 0.3;          // le signal en ligne
    float line = glow(abs(uv.y - y), 0.005);
    return float4(max(trail, hue(s.time * 0.05) * line), 1.0);
}
```

Changez `0.99` en `1.01` et la traînée tombe vers le centre. Changez `0.94` pour l'allonger ou
la raccourcir. Ajoutez une rotation à `from` et elle tourbillonne.

`* 0.94` estompe une fois par image : deux fois plus vite sur un écran qui en montre deux fois
plus. Pour une traînée qui dure pareil partout, écrivez `* pow(0.94, s.delta * 60.0)` : le même
effacement sur un écran courant, et le bon sur les autres. La traînée cesse alors de s'estomper
pendant la pause.

### Deux vumètres

Une aiguille par canal, et un voyant pour sa crête. Les niveaux vont de 0 à 1 comme tous les
autres ; pour une échelle en décibels, `20.0 * log10(max(niveau, 0.001))` donne environ -60 à 0.
C'est l'image d'un vumètre, pas un appareil étalonné.

```tmviz
// tmviz 1
// name: Recipe - two meters

static float3 meter(float2 p, float level, float crest) {
    float2 from = p - float2(0.0, -0.35);                       // le pivot de l'aiguille
    float angle = mix(-0.8, 0.8, level);                         // où pointe l'aiguille
    float needle = glow(abs(atan2(from.x, from.y) - angle) * length(from), 0.004) * step(length(from), 0.6);
    float lamp = glow(length(p - float2(0.3, 0.2)), 0.02) * step(0.8, crest);   // allumé par une crête forte
    return float3(0.9, 0.8, 0.5) * needle + float3(1.0, 0.1, 0.05) * lamp;
}

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv);
    float3 colour = meter(p - float2(-0.6, 0.0), s.left, s.peakLeft)
                  + meter(p - float2(0.6, 0.0), s.right, s.peakRight);
    return float4(colour, 1.0);
}
```

### Un éclair sur le battement

```tmviz
// tmviz 1
// name: Recipe - beat

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv);
    float radius = 0.2 + 0.6 * (1.0 - s.beat);       // un anneau qui s'ouvre après chaque battement
    float ring = smoothstep(0.05, 0.0, abs(length(p) - radius)) * s.beat;
    float3 base = float3(0.02, 0.03, 0.08) * (1.0 + 2.0 * s.level);
    return float4(base + float3(1.0, 0.8, 0.5) * ring, 1.0);
}
```

### Vos propres couleurs

`mix` entre des couleurs que vous choisissez, à la place de `hue`.

```tmviz
// tmviz 1
// name: Recipe - palette

static float3 palette(float t) {
    float3 night = float3(0.05, 0.02, 0.20);
    float3 ember = float3(0.90, 0.25, 0.10);
    float3 gold = float3(1.00, 0.85, 0.40);
    return t < 0.5 ? mix(night, ember, t * 2.0) : mix(ember, gold, t * 2.0 - 1.0);
}

float4 scene(Scene s, float2 uv) {
    float level = history(s, uv.x, uv.y);            // le passé défile vers le haut
    return float4(palette(level), 1.0);
}
```

### Des miroirs

Pliez les coordonnées avant de dessiner : ce que vous dessinez est répété.

```tmviz
// tmviz 1
// name: Recipe - mirror

float4 scene(Scene s, float2 uv) {
    float2 p = abs(centered(s, uv));                 // quatre copies en miroir
    float level = spectrum(s, clamp(p.x / s.aspect, 0.0, 1.0));
    float shape = smoothstep(0.02, 0.0, abs(p.y - level * 0.8));
    return float4(hue(p.x * 0.3 + s.time * 0.02) * shape, 1.0);
}
```

### La pochette

```tmviz
// tmviz 1
// name: Recipe - cover

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv) / (0.7 + 0.1 * s.beat);   // la pochette pulse sur le battement
    float4 picture = cover(s, p * 0.5 + 0.5);
    float3 back = float3(0.03) + hue(s.time * 0.02) * 0.2 * s.level;
    return float4(mix(back, picture.rgb, picture.a), 1.0);
}
```

### La lumière ajoutée comme de la lumière

Les couleurs lues et rendues sont celles de l'écran (sRGB), et en additionner deux n'est pas
additionner deux lumières : les halos sortent un peu plats. Pour une lampe, un reflet ou un verre, passez en lumière,
additionnez là, et revenez. Rien ne vous y oblige : toutes les visualisations fournies mélangent
directement les couleurs de l'écran.

```tmviz
// tmviz 1
// name: Recipe - light added as light

static float3 toLight(float3 c) { return pow(max(c, 0.0), float3(2.2)); }           // de l'écran à la lumière
static float3 toScreen(float3 c) { return pow(max(c, 0.0), float3(1.0 / 2.2)); }    // et retour

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv);
    float3 wall = toLight(hue(0.6) * 0.35);
    float3 lamp = float3(1.0, 0.5, 0.1) * exp(-length(p) * 3.0) * (0.2 + s.bass);
    return float4(toScreen(wall + lamp), 1.0);
}
```

## Quand ça ne marche pas

**Où lire l'erreur.** Ouvrez **Réglages › Visualisations**. Une visualisation qui contient une faute
reste dans la liste avec un avertissement orange et le message en dessous. Un fichier que
TuneMender n'a même pas pu lire comme une visualisation est listé sous **Fichiers écartés**. Corrigez le
fichier et enregistrez : la liste se met à jour toute seule.

Un message ressemble à ceci :

```
ligne 5:12: error: use of undeclared identifier 'nothing'
```

`5` est la ligne dans votre fichier, `12` la colonne.

**Les fautes habituelles.**

| Message | Cause | Correction |
|---|---|---|
| La première ligne doit être « // tmviz 1 ». | Le fichier commence par autre chose, même une ligne vide de code ou un titre. | Mettez `// tmviz 1` sur la toute première ligne. |
| La ligne « // name: … » manque dans l'en-tête. | Pas de nom. | Ajoutez `// name: Ma visualisation` sous la première ligne. |
| Un bloc en fin de fichier est mal formé. | Un bloc `/* tmviz …` n'a pas de `*/`, porte un nom avec d'autres signes que lettres, chiffres et `_`, ou est suivi d'autre chose. | Gardez les blocs en dernier dans le fichier, chacun fermé par `*/` ; ou retirez l'image et remettez-la avec **Ajouter une image…**. |
| L'image « … » est illisible. | Le Base64 est abîmé, ou le fichier n'est pas une image PNG, JPEG, WebP ou HEIC. | Remettez l'image à partir de son fichier d'origine. |
| L'image « … » est trop grande (4096 points de côté et 4 Mo au plus). | L'image dépasse ce qu'une visualisation peut embarquer. | Réduisez-la, ou ajoutez-la avec **Ajouter une image…**, qui le fait pour vous. |
| L'image « … » est tournée par une marque dans son fichier : enregistrez-la de nouveau à l'endroit. | Un appareil photo a écrit l'image couchée, avec une marque qui dit comment la tourner ; la carte graphique ne lit pas cette marque. | Ajoutez-la avec **Ajouter une image…**, qui l'écrit à l'endroit, ou exportez-la de nouveau depuis un éditeur d'images. |
| `use of undeclared identifier 'IMG_…'` | Le code nomme une image que le fichier n'embarque plus, ou sous un autre nom. | Remettez l'image, ou changez le nom dans le code. |
| Une visualisation contient au plus 4 images. / Deux images s'appellent « … ». | Trop de blocs, ou deux fois le même nom. | Retirez-en un, ou renommez-le. |
| Les images d'une visualisation sont trop grandes ensemble (16 777 216 pixels en tout au plus). | Leurs largeurs fois leurs hauteurs demandent trop de mémoire à la carte graphique. | Réduisez les plus grandes. |
| Trop d'un coup : cette visualisation a été laissée de côté. | Les visualisations déposées ensemble pèsent plus de 96 Mo. | Redéposez à part celles qui ont été laissées de côté. |
| Le fichier est trop lourd (12 Mo au plus). | Le code et les images pèsent trop ensemble. | Utilisez JPEG ou WebP pour les images qui n'ont pas besoin de transparence. |
| `use of undeclared identifier 'vec3'` | Un type de GLSL. | Utilisez `float3` (voir la table plus haut). |
| `use of undeclared identifier 'x'` | Un nom jamais déclaré, ou une faute de frappe. | Déclarez-le (`float x = …;`) ou corrigez-le. |
| `no matching function for call to 'mod'` / `'atan'` | Une fonction de GLSL. | `fmod(a, b)`, `atan2(y, x)`. |
| `expected ';'` | Un point-virgule oublié, en général sur la ligne *d'avant* celle indiquée. | Ajoutez-le. |
| `cannot initialize a variable of type 'float' with … 'float2'` | Deux nombres là où un seul est attendu. | Prenez-en un : `.x` ou `.y`. |
| La visualisation est listée mais l'image est noire. | La couleur rendue vaut 0 partout, ou `previous` est utilisé sans `// feedback: true`. | Rendez `float4(uv, 0.0, 1.0)` pour vérifier que la visualisation tourne, puis reconstruisez. |

**L'image paraît brute.** Trois habitudes donnent la finition des visualisations fournies. Dessinez les
traits avec `glow(distance, width)` plutôt qu'avec `step` : ils gagnent un bord doux et un halo.
Suivez le signal avec `curve` plutôt qu'avec `wave` quand vous voulez une ligne et non chacun de
ses tremblements. Et dans une visualisation avec retour d'image, lisez `previous` légèrement flou (la
moyenne de quelques points voisins) : les traînées restent lisses en s'étirant.
`Visualizations/fluid.tmviz` montre les trois.

**La visualisation est lente.** TuneMender dessine d'abord une visualisation lente à la moitié de la taille ; si
cela ne suffit pas, il revient aux barres et le dit. Le coût d'une visualisation est ce que fait `scene`
multiplié par le nombre de points : raccourcissez les boucles (64 tours, c'est déjà beaucoup),
et n'appelez `previous`, `history` et `cover` qu'autant que nécessaire.

**Repartir de quelque chose qui marche.** Dans **Réglages › Visualisations**, le menu `…` de
chaque visualisation propose **Dupliquer pour modifier** : il copie la visualisation dans votre dossier sous un
nouveau nom. **Afficher le fichier** montre n'importe quelle visualisation, fournies comprises, pour
que vous puissiez la lire.

## Les images embarquées dans une visualisation

Certaines choses se montrent mieux qu'elles ne se calculent : le corps d'une machine, une
matière, un dessin. Une visualisation peut embarquer jusqu'à quatre images, et ne dessiner par-dessus
que ce qui vit avec la musique.

Une image s'écrit **après le code**, à la fin du fichier, dans un bloc de commentaire :

```
/* tmviz image plate
iVBORw0KGgoAAAANSUhEUgAA…        (le fichier image, en Base64, sur autant de lignes qu'on veut)
*/
```

- `plate` est son nom : lettres, chiffres et `_`, 32 au plus, chaque nom une seule fois par fichier.
- Le contenu est le fichier image tel quel — PNG, JPEG, WebP ou HEIC — en Base64.
- Inutile de l'écrire à la main : dans **Réglages › Visualisations**, le menu **…** de n'importe
  quelle visualisation du dossier propose **Ajouter une image…**, qui écrit le bloc (et réduit
  l'image si elle dépasse les limites), et **Retirer l'image**.
- Le code lit les images par numéro, dans l'ordre du fichier : `image(s, 0, uv)` est la première.
  Chacune a aussi une constante à son nom, ici `IMG_plate` : `image(s, IMG_plate, uv)` continue
  de marcher quand vous changez leur ordre.
- Limites : quatre images ; chaque fichier image au plus 4 Mo (4 × 1024 × 1024 octets, avant le
  Base64, qui l'allonge d'un tiers) et 4096 pixels de côté ; toutes les images d'une visualisation
  ensemble au plus 16 777 216 pixels, largeur fois hauteur additionnées (une de 4096 × 4096, ou
  quatre de 2048 × 2048 : environ 85 Mo sur la carte graphique) ; le `.tmviz` entier au plus
  12 Mo.
- Les couleurs sont celles du fichier, en sRGB : une image enregistrée avec un autre profil de
  couleur y est convertie, une image sans profil est prise telle quelle. Une image qui sert de
  masque (une lumière par canal, par exemple), enregistrée sans profil ou en sRGB, ressort comme
  peinte. L'opacité est à part de la couleur (elle n'y est pas multipliée) :
  `mix(derriere, image.rgb, image.a)` pose une image sur ce qui est derrière, sans liseré sombre
  autour de ce qui est détouré. Là où une image est entièrement transparente, elle n'a pas de
  couleur : n'y cachez pas de nombres. Les nombres lus sont ceux, sRGB, du fichier, non rendus
  linéaires, et ce que vous rendez est affiché tel quel, en sRGB : rien n'est converti à
  l'entrée ni à la sortie, et les mélanges se font sur ces nombres. Une image est lue en douceur, avec des copies réduites
  d'elle-même qui la gardent propre dessinée en petit. Son haut est à `uv.y = 1`.
- Une image doit être à l'endroit dans son fichier. Une photo qu'un appareil a marquée comme
  tournée est refusée quand elle est écrite à la main ; **Ajouter une image…** l'écrit à
  l'endroit pour vous.
- Rien ne peut suivre les blocs. Le compilateur ne les voit jamais : les numéros de ligne des
  erreurs ne changent pas.

```tmviz
// tmviz 1
// name: Recipe - picture

float4 scene(Scene s, float2 uv) {
    float2 p = centered(s, uv);
    float2 inside = p / float2(0.8 * imageAspect(s, 0), 0.8) + 0.5;   // l'image garde sa forme
    float4 plate = image(s, 0, inside);
    float3 back = hue(s.time * 0.02) * 0.3 * s.level;
    float3 lamp = float3(1.0, 0.5, 0.1) * exp(-length(p) * 4.0) * s.bass;  // dessiné par-dessus
    return float4(mix(back, plate.rgb, plate.a) + lamp, 1.0);
}
```

La recette ci-dessus donne à l'image une hauteur de 0,8 dans les unités de `centered`, où la
fenêtre est haute de 2 (donc 40 % de sa hauteur), quelle que soit sa largeur : une image très
large dépasse des bords. Pour montrer une image entière, aussi grande que la fenêtre le
permet :

```tmviz
// tmviz 1
// name: Recipe - whole picture

float4 scene(Scene s, float2 uv) {
    float a = imageAspect(s, 0);
    float h = min(1.0, s.aspect / a);      // max au lieu de min remplit la fenêtre, et rogne
    float4 plate = image(s, 0, centered(s, uv) / (2.0 * h * float2(a, 1.0)) + 0.5);
    return float4(plate.rgb * plate.a, 1.0);
}
```

L'image voyage avec la visualisation : n'y mettez que des images que vous avez le droit de partager, et
dites d'où elles viennent dans l'en-tête (`// license: …`).

## Partager une visualisation

Une visualisation est son seul fichier : envoyez-le, et qui le reçoit le dépose dans son dossier des
visualisations, ou sur la fenêtre de TuneMender. Il ne faut rien d'autre, et une visualisation n'a
aucun accès à ses fichiers ni au réseau.

`// tmviz 1` est une promesse : tout ce que décrit ce guide continue de marcher dans les
versions suivantes de TuneMender. Les blocs `/* tmviz <genre> <nom>` en fin de fichier sont la
façon dont le format grandit : un genre qu'un TuneMender ne connaît pas est ignoré, et la
visualisation joue quand même. Cela vaut pour ce qu'une visualisation embarque, pas pour ce que son code
appelle : une visualisation qui appelle une fonction qu'un TuneMender n'a pas est refusée par lui avec
l'erreur du compilateur, et écartée. La règle est celle-ci :
un ajout qu'un TuneMender plus ancien refuse de lui-même reste en `tmviz 1`. Un changement
qu'un TuneMender plus ancien accepterait en le dessinant mal, ou qui ferait dessiner autrement
une visualisation d'aujourd'hui, est ce pour quoi `// tmviz 2` existe : un TuneMender plus ancien
écarte ces visualisations avec un message clair.

## Des exemples à lire

Quatre visualisations écrites pour être lues, chaque ligne expliquée, sont dans
[`docs/examples`](examples) : `hello.tmviz`, `bars.tmviz`, `feedback.tmviz` et `picture.tmviz` (les commentaires
y sont en anglais). Les cent quarante et une visualisations fournies viennent de [`Visualizations`](../Visualizations)
à la racine du dépôt, et sont installées dans votre dossier ; les plus courtes pour commencer sont
`waterfall.tmviz`, `bars.tmviz` et `scope.tmviz`.
