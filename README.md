# GPU Turbo — Optimiseur NVIDIA (Electron)

Application de bureau Windows pour optimiser une carte graphique NVIDIA avec deux profils :

| | **Haute Perf** | **Full Perf** |
|---|---|---|
| Usage | PC de jeu au quotidien | Performances maximales, sans compromis |
| Plan d'alimentation | Performances élevées | Performances optimales (Ultimate) + CPU à 100 % |
| Gestion d'alimentation du GPU | Normal | Préférer les performances maximales |
| Mode faible latence | Activé | Ultra |
| Filtrage des textures | Qualité | Haute performance |
| Cache de shaders | 10 Go | 100 Go |
| Limite de puissance du GPU | inchangée | maximum du BIOS de la carte (réappliquée au démarrage) |
| Extras | — | limitation réseau off, boost du premier plan, CUDA P2 off, télémétrie off |

Communs aux deux : HAGS, Mode Jeu, Game DVR coupé, optimisations des jeux fenêtrés, priorité MMCSS des jeux,
PCIe ASPM off, USB toujours actif, fréquence d'écran la plus élevée.

Chaque réglage peut être coché/décoché individuellement avant d'appliquer.

![Tableau de bord](docs/tableau-de-bord.png)

## Fonctions

- **Tableau de bord temps réel** : température, charge, fréquences, consommation, VRAM, ventilateur, P-state, lien PCIe (via `nvidia-smi`, 1 mesure/s).
- **Profils Haute Perf / Full Perf** avec choix réglage par réglage.
- **Restauration complète** : chaque valeur d'origine est sauvegardée dans `%ProgramData%\GPUTurbo\backup.json` avant modification ; « Restaurer » remet tout exactement comme avant.
- **Point de restauration Windows** automatique (optionnel) avant chaque application.
- **Jeux & applis** : force le GPU NVIDIA pour un jeu (utile sur portable Optimus).
- **Journal** détaillé de chaque opération (`%ProgramData%\GPUTurbo\gpu-turbo.log`).

## Installation (développement)

Prérequis : Windows 10 2004+ / Windows 11, pilote NVIDIA récent, [Node.js](https://nodejs.org) 20+.

```bash
npm install
```

```bash
npm start
```

L'application demande à être relancée en administrateur (bouton dans le bandeau) : c'est nécessaire pour modifier le registre machine, les plans d'alimentation et la limite de puissance.

## Créer l'installeur `.exe`

```bash
npm run dist
```

Produit dans `dist/` un installeur NSIS et une version portable. L'exécutable demande automatiquement les droits administrateur.

## Architecture

```
main.js           processus principal Electron : fenêtre, IPC, monitoring nvidia-smi
preload.js        pont sécurisé (contextIsolation + sandbox) -> window.gpuTurbo
src/              interface (HTML/CSS/JS sans framework)
  catalog.js      liste des optimisations et contenu des profils
engine/engine.ps1 moteur PowerShell : applique / restaure, sortie JSON ligne par ligne
```

Les réglages du **pilote NVIDIA** sont écrits dans le profil global via
[NVIDIA Profile Inspector](https://github.com/Orbmu2k/nvidiaProfileInspector) (open source), téléchargé
automatiquement au premier usage et lancé en mode `-silentImport -mergeImport` : seuls les réglages listés
sont modifiés, le reste de votre profil est conservé.

## À savoir

- Redémarrez après application (HAGS et plusieurs réglages Windows l'exigent).
- Full Perf augmente la consommation au repos et la chaleur : déconseillé sur batterie.
- La limite de puissance n'est pas modifiable sur la plupart des GPU de portables (le journal l'indique).
- Les réglages du pilote ne peuvent pas être relus sans exporter la base du pilote : leur état affiché vient de la sauvegarde. En cas de doute, « Restaurer » dans le Panneau de configuration NVIDIA remet le pilote à zéro.
- Aucun overclocking des fréquences, aucune protection de sécurité Windows désactivée.

Projet indépendant, non affilié à NVIDIA Corporation.
