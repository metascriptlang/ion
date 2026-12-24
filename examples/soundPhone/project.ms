import { Project, Target } from "../../tooling/generator/description";
import { bundlePrefix } from "../../tooling/generator/plugins";

export const project: Project = {
	name: "IonSound",
	targets: [
		{ ...Target.iosApp("IonSound", "main.ms"), assets: ["assets"] },
		{ ...Target.androidApp("IonSoundDroid", "main.ms"), assets: ["assets"] },
	],
	plugins: [bundlePrefix("dev.ion")],
};
