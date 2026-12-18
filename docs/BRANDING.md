# Codex Bridge — Identité graphique

L’icône retenue est un pont suspendu simple : deux pylônes et un tablier blancs,
avec un dégradé vert turquoise → cyan → bleu clair sur la courbe supérieure.
Le logo horizontal réunit cette icône, le nom du produit et la signature de marque.

- Icône : `frontend/assets/branding/codex_bridge_icon.png`.
- Logo maître : `frontend/assets/branding/codex_bridge_logo.svg`.
- Logo Flutter : `frontend/assets/branding/codex_bridge_logo.png`.
- Icônes Android : `frontend/android/app/src/main/res/mipmap-*/ic_launcher.png`.

L’icône a été générée puis modifiée avec l’outil intégré `imagegen`.
Le prompt de création du pont original figure dans `branding/proposals/PROMPTS.md`,
proposition 3. Le prompt de modification final est reproduit ci-dessous.
Le logo est assemblé à partir de cette icône et de Nunito Sans converti en tracés.
Le script `scripts/generate-brand-wordmark.swift`, exécuté sur macOS avec la
racine du projet en argument, reconstruit le SVG sans police externe.
Le PNG Flutter est une rasterisation du SVG avec fond transparent.
Les ressources finales sont incluses ; leur reconstruction n’est pas nécessaire
pour compiler l’application.

## Prompt de modification finale

```text
Use case: precise-object-edit. Edit the attached Codex Bridge app icon. Preserve its exact composition, rounded-square blue gradient badge, two white vertical bridge pylons, and straight white horizontal bridge deck.
CHANGE ONLY THE SINGLE CURVED UPPER BRIDGE CABLE: replace its white fill with a smooth luminous but flat turquoise-green to light-blue gradient. Start at its left end in fresh turquoise-green (#37E6B0), transition through vivid cyan (#36DCF2) at the middle, finish at the right end in clear light blue (#70CBFF). The gradient must be contained precisely inside the existing curved cable shape, with the same thickness and smooth silhouette. The two vertical supports and straight horizontal deck must remain pure white. Keep all other pixels and geometry as close to the source as possible.
This is the chosen third bridge proposal: do not change the bridge design or introduce code brackets, robots, extra cables, text, letters, borders, a background scene, shadows, glow or 3D effects. Preserve transparency only outside the rounded-square corners. Crisp vector-like edges, clean and legible at small app-icon sizes. Deliver only the edited icon.
```

Nunito Sans conserve sa licence SIL OFL 1.1 ; voir les mentions tierces et
`frontend/assets/fonts/OFL.txt`.
