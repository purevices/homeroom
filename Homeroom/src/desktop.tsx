import { createRoot } from "react-dom/client";

// The manual (class) edition keeps its original dashboard and global styles; the automatic
// edition loads the new app. Each loads only its own CSS so the two never mix.
const root = createRoot(document.getElementById("root")!);
if ((window as Window & { homeroomManual?: boolean }).homeroomManual) {
  Promise.all([import("./components/classbell/Classbell"), import("./styles.css")]).then(
    ([{ Classbell }]) => root.render(<Classbell manual />),
  );
} else {
  import("./automatic/App").then(({ App }) => root.render(<App />));
}
