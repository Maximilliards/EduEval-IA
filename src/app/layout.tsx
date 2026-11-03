import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "EduEVAL IA",
  description: "Préparation d’épreuves pour l’enseignement supérieur.",
};

export default function RootLayout({ children }: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="fr">
      <body className="min-h-screen antialiased">{children}</body>
    </html>
  );
}
