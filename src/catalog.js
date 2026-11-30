'use strict';

/* Catalogue des optimisations affichées dans l'interface.
   Les identifiants doivent correspondre à ceux de engine/engine.ps1. */

window.CATALOG = {
  groups: {
    power: 'Alimentation',
    windows: 'Windows',
    driver: 'Pilote NVIDIA',
    gpu: 'Carte graphique',
  },

  presets: {
    HautePerf: {
      label: 'Haute Perf',
      tweaks: [
        'power_plan', 'power_pcie', 'power_usb',
        'hags', 'gamemode', 'gamedvr', 'windowed_opt', 'mmcss',
        'nv_power', 'nv_latency', 'nv_texture', 'nv_threaded', 'nv_shadercache', 'nv_refresh',
      ],
    },
    FullPerf: {
      label: 'Full Perf',
      tweaks: [
        'power_plan', 'power_pcie', 'power_usb', 'power_cpu',
        'hags', 'gamemode', 'gamedvr', 'windowed_opt', 'mmcss', 'network_throttle', 'priority_sep',
        'nv_power', 'nv_latency', 'nv_texture', 'nv_threaded', 'nv_shadercache', 'nv_refresh', 'nv_cuda_p2',
        'nv_powerlimit', 'nv_telemetry',
      ],
    },
  },

  tweaks: {
    power_plan: {
      group: 'power', label: 'Plan d\'alimentation performance',
      values: { HautePerf: 'Performances élevées', FullPerf: 'Performances optimales' },
      desc: 'Crée un plan dédié (copie) et l\'active. Votre plan actuel est conservé et réactivé par Restaurer.',
    },
    power_pcie: {
      group: 'power', label: 'PCI Express sans économie d\'énergie',
      values: { HautePerf: 'ASPM off', FullPerf: 'ASPM off' },
      desc: 'Évite la latence de réveil du lien PCIe entre le processeur et la carte graphique.',
    },
    power_usb: {
      group: 'power', label: 'USB toujours actif',
      values: { HautePerf: 'Activé', FullPerf: 'Activé' },
      desc: 'Désactive la suspension sélective USB : pas de micro-coupures de souris ou de clavier.',
    },
    power_cpu: {
      group: 'power', label: 'Processeur à pleine vitesse',
      values: { FullPerf: '100 %' },
      desc: 'État minimal du processeur à 100 %, parcage des cœurs désactivé, disques jamais en veille.',
    },
    hags: {
      group: 'windows', label: 'Planification GPU matérielle (HAGS)',
      values: { HautePerf: 'Activée', FullPerf: 'Activée' },
      desc: 'Le GPU gère lui-même sa mémoire vidéo : latence réduite. Requis pour DLSS Frame Generation. Redémarrage requis.',
    },
    gamemode: {
      group: 'windows', label: 'Mode Jeu Windows',
      values: { HautePerf: 'Activé', FullPerf: 'Activé' },
      desc: 'Donne la priorité au jeu et suspend Windows Update pendant les parties.',
    },
    gamedvr: {
      group: 'windows', label: 'Enregistrement en arrière-plan',
      values: { HautePerf: 'Désactivé', FullPerf: 'Désactivé' },
      desc: 'Coupe la capture vidéo permanente de la Xbox Game Bar (Game DVR).',
    },
    windowed_opt: {
      group: 'windows', label: 'Optimisations des jeux fenêtrés',
      values: { HautePerf: 'Activées', FullPerf: 'Activées' },
      desc: 'Modèle de présentation « flip » pour les jeux DirectX 10/11 en fenêtré : latence réduite, VRR et Auto HDR.',
    },
    mmcss: {
      group: 'windows', label: 'Priorité multimédia des jeux',
      values: { HautePerf: 'Élevée', FullPerf: 'Élevée' },
      desc: 'Planificateur MMCSS : catégorie « High » et priorité GPU 8 pour la tâche Games.',
    },
    network_throttle: {
      group: 'windows', label: 'Limitation réseau multimédia',
      values: { FullPerf: 'Désactivée' },
      desc: 'NetworkThrottlingIndex désactivé : aucune limitation des paquets réseau pendant la lecture multimédia.',
    },
    priority_sep: {
      group: 'windows', label: 'Boost du programme au premier plan',
      values: { FullPerf: '0x26' },
      desc: 'Win32PrioritySeparation = 0x26 : quanta courts et variables, priorité maximale au jeu actif.',
    },
    nv_power: {
      group: 'driver', label: 'Gestion de l\'alimentation',
      values: { HautePerf: 'Normal', FullPerf: 'Performances max' },
      desc: 'Full Perf maintient le GPU à haute fréquence en permanence : aucune montée en régime, mais plus de consommation au repos.',
    },
    nv_latency: {
      group: 'driver', label: 'Mode faible latence',
      values: { HautePerf: 'Activé', FullPerf: 'Ultra' },
      desc: 'Limite la file d\'images préparées par le processeur. Les jeux avec NVIDIA Reflex utilisent leur propre réglage.',
    },
    nv_texture: {
      group: 'driver', label: 'Filtrage des textures',
      values: { HautePerf: 'Qualité', FullPerf: 'Haute performance' },
      desc: 'Full Perf active aussi l\'optimisation anisotrope : quelques images de plus, qualité très légèrement réduite.',
    },
    nv_threaded: {
      group: 'driver', label: 'Optimisation filetée',
      values: { HautePerf: 'Auto', FullPerf: 'Activée' },
      desc: 'Répartit le travail du pilote OpenGL sur plusieurs cœurs du processeur.',
    },
    nv_shadercache: {
      group: 'driver', label: 'Cache de shaders',
      values: { HautePerf: '10 Go', FullPerf: '100 Go' },
      desc: 'Moins de recompilations de shaders, donc moins de saccades (stutter) en jeu.',
    },
    nv_refresh: {
      group: 'driver', label: 'Fréquence d\'actualisation préférée',
      values: { HautePerf: 'La plus élevée', FullPerf: 'La plus élevée' },
      desc: 'Utilise la fréquence maximale de l\'écran dans les jeux en plein écran.',
    },
    nv_cuda_p2: {
      group: 'driver', label: 'CUDA : forcer l\'état P2',
      values: { FullPerf: 'Désactivé' },
      desc: 'La mémoire vidéo reste à pleine fréquence pendant le calcul (IA, rendu 3D, encodage).',
    },
    nv_powerlimit: {
      group: 'gpu', label: 'Limite de puissance maximale',
      values: { FullPerf: 'Max' },
      desc: 'Monte la limite de puissance au maximum autorisé par le BIOS de la carte, réappliquée à chaque démarrage. Plus de chaleur et de bruit.',
    },
    nv_telemetry: {
      group: 'gpu', label: 'Télémétrie NVIDIA',
      values: { FullPerf: 'Désactivée' },
      desc: 'Désactive le service NvTelemetryContainer s\'il est présent (anciens pilotes).',
    },
  },
};
