// Runs inside Blockbench and hands snapshots of the open model to the native side.
(() => {
	const native = message => webkit.messageHandlers.native.postMessage(message);
	const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
	let ready = false;
	let warned = false;

	async function snapshot() {
		if (!ready || !Project) return;
		if (!Outliner.root.length && !Project.textures.length) return;
		try {
			const model = Codecs.project.compile({compressed: false, backup: true, raw: true});
			const versionWritten = await native({op: 'snapshot', uuid: Project.uuid, name: Project.name || '', data: JSON.stringify(model)});
			warned = false;
			if (versionWritten) Blockbench.showQuickMessage('Automatisch gespeichert', 1500);
		} catch (err) {
			console.error(err);
			if (warned) return;
			warned = true;
			Blockbench.showMessageBox({
				title: 'Automatisches Speichern fehlgeschlagen',
				message: `Bitte jetzt von Hand speichern (Datei > Projekt speichern). Grund: ${err.message || err}`
			});
		}
	}

	async function restore({uuid, data}) {
		try {
			const model = JSON.parse(data);
			// Formats from plugins (e.g. GeckoLib) appear a moment after startup
			for (let i = 0; i < 150 && !Formats[model.meta.model_format]; i++) await sleep(100);
			if (!Formats[model.meta.model_format]) throw new Error(`Format ${model.meta.model_format} fehlt`);
			setupProject(Formats[model.meta.model_format], uuid);
			Codecs.project.parse(model, 'backup.bbmodel');
			Project.saved = false;
			await sleep(40);
			return true;
		} catch (err) {
			console.error(err);
			// Move the good state to Files first, then drop the half-loaded model so nobody keeps working on it
			try {
				await native({op: 'release', uuid});
			} finally {
				if (Project && Project.uuid == uuid) await Project.close(true);
			}
			return false;
		}
	}

	async function restoreAll({projects, crashedOnRestore}) {
		let complete = !crashedOnRestore;
		let error;
		for (const project of projects) {
			try {
				complete = await restore(project) && complete;
			} catch (err) {
				error = err;
			}
		}
		if (error) throw error;
		if (!complete) {
			Blockbench.showMessageBox({
				title: 'Nicht alles konnte wieder geöffnet werden',
				message: 'Die letzte Sicherung liegt in der App „Dateien“ unter Auf meinem iPad > ModellPad > Autospeicher.'
			});
		}
	}

	// WebKit drops all but one of several downloads started in a row, so files are collected and handed over together
	let exports = [];
	let exportTimer;
	function exportLink(link) {
		if (!link.hasAttribute('download') || !/^(blob|data):/.test(link.href)) return false;
		const file = fetch(link.href).then(response => response.blob()).then(blob => new Promise((resolve, reject) => {
			const reader = new FileReader();
			reader.onload = () => resolve({name: link.download, data: reader.result.slice(reader.result.indexOf(',') + 1)});
			reader.onerror = () => reject(reader.error);
			reader.readAsDataURL(blob);
		}));
		exports.push(file);
		clearTimeout(exportTimer);
		exportTimer = setTimeout(async () => {
			const files = exports;
			exports = [];
			try {
				await native({op: 'export', files: await Promise.all(files)});
			} catch (err) {
				console.error(err);
				Blockbench.showMessageBox({title: 'Speichern fehlgeschlagen', message: String(err.message || err)});
			}
		}, 300);
		return true;
	}
	const {click} = HTMLElement.prototype;
	HTMLAnchorElement.prototype.click = function() {
		if (!exportLink(this)) click.call(this);
	};
	HTMLAnchorElement.prototype.dispatchEvent = function(event) {
		return event.type == 'click' && exportLink(this) || EventTarget.prototype.dispatchEvent.call(this, event);
	};
	addEventListener('click', event => {
		const link = event.target.closest?.('a[download]');
		if (link && exportLink(link)) event.preventDefault();
	}, true);

	async function start() {
		while (!window.Blockbench?.setup_successful) await sleep(100);
		// Closing a model needs Blockbench's own database, which opens a moment later
		for (let i = 0; i < 50 && !AutoBackup.db; i++) await sleep(100);
		// Replaced by the native snapshots, two recovery lists would only confuse
		settings.recovery_save_interval.set(0);
		clearTimeout(AutoBackup.loop_timeout);

		let interval = 30;
		try {
			const saved = await native({op: 'restore'});
			interval = saved.interval;
			await restoreAll(saved);
		} catch (err) {
			console.error(err);
			Blockbench.showMessageBox({
				title: 'Sichern gerade nicht möglich',
				message: `Bitte auf dem iPad Speicherplatz freigeben und die App neu starten. Der letzte Stand bleibt erhalten. Grund: ${err.message || err}`
			});
		}
		// Whatever went wrong above, autosave has to run
		ready = true;

		Blockbench.on('save_editor_state', snapshot); // before switching to another tab
		Blockbench.on('close_project', ({project}) => {
			snapshot();
			native({op: 'close', uuid: project.uuid}).catch(console.error); // stays open for the next start
		});
		setInterval(snapshot, interval * 1000);
		window.padSnapshot = snapshot; // called when the app goes to the background
	}
	start();
})();
