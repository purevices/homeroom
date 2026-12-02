import { createFileRoute } from "@tanstack/react-router";
import { Classbell } from "@/components/classbell/Classbell";

export const Route = createFileRoute("/")({
  head: () => ({
    meta: [
      { title: "Homeroom — Today's classes" },
      { name: "description", content: "See your class schedule, count down to the next class and join Teams in one tap." },
      { property: "og:title", content: "Homeroom — Today's classes" },
      { property: "og:description", content: "See your class schedule, count down to the next class and join Teams in one tap." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary_large_image" },
    ],
  }),
  component: Classbell,
});
