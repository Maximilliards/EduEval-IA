# EduEVAL IA

Application web EduEVAL IA, initialisée avec Next.js App Router, TypeScript, Tailwind CSS et ESLint.

## Prérequis

- Node.js 22 ou version compatible avec Next.js
- npm

## Démarrage local

Depuis ce dossier (`edueval-app`) :

```bash
npm install
npm run dev
```

Puis ouvrir [http://localhost:3000](http://localhost:3000).

## Commandes utiles

```bash
npm run lint   # Vérifier le code avec ESLint
npm run build  # Compiler l’application pour la production
npm run start  # Démarrer la version compilée
```

## Structure source

- `src/app` : routes et mise en page App Router
- `src/components` : composants partagés
- `src/features` : modules fonctionnels
- `src/lib` : utilitaires et futures intégrations de services
- `src/hooks` : hooks React partagés
- `src/types` : types TypeScript partagés

L’alias TypeScript `@/*` pointe vers `src/*`. Les intégrations Supabase et IA ne sont pas encore configurées.
