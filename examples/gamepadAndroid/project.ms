import { Project, Target } from "../../tooling/generator/description";
import { bundlePrefix } from "../../tooling/generator/plugins";

export const project: Project = {
	name: "IonGamepad",
	targets: [Target.androidApp("IonGamepad", "main.ms")],
	plugins: [bundlePrefix("dev.ion")],
};
