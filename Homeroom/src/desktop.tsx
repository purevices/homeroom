import { createRoot } from "react-dom/client";
import { Classbell } from "./components/classbell/Classbell";
import "./styles.css";

createRoot(document.getElementById("root")!).render(<Classbell manual={!!(window as Window & { homeroomManual?: boolean }).homeroomManual} />);
