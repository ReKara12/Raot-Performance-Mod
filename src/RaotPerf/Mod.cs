using System;
using System.Collections.Generic;
using System.IO;
using MelonLoader;
using UnityEngine;
using UnityEngine.Rendering;

[assembly: MelonInfo(typeof(RaotPerf.Mod), "RaotPerf", "0.7.1", "RaotPerf")]
[assembly: MelonGame("RoarkInc", "raot")]

namespace RaotPerf
{
	// CPU-side fixes for RAOT in DirectX 11. Settings: UserData\MelonPreferences.cfg [RaotPerf].
	public class Mod : MelonMod
	{
		private const int ScalerEvery = 16;

		private MelonPreferences_Entry<bool> msgFilter, throttleScaler, camMouseOff, uploadBuffer;

		private MelonPreferences_Entry<int> inputMergeHz, networkUpdateMs;

		private KeyCode menuKey = KeyCode.F8;

		private bool inMatch;

		private bool menuOpen;

		// raot.exe -raotperf-selftest: logs the state in the main menu and quits.
		private readonly bool selfTest = Array.IndexOf(Environment.GetCommandLineArgs(), "-raotperf-selftest") >= 0;

		private float selfTestAt = -1f;

		private string lastUpdateError;

		// native
		private bool nativeTried, windowHooked;

		private float nextHookTry;

		private int sentFilter = -1, sentCursor = -1, sentMerge = -1, mergeResult;

		private int scalerSlot = -99, sentScaler = -1;

		private int screenW, screenH;

		private float screenChangedAt;

		// camera OnMouse raycasts
		private readonly Dictionary<IntPtr, int> savedEventMasks = new Dictionary<IntPtr, int>();

		private bool eventMasksOff, eventMaskWarned;

		private float nextEventMask;

		// upload buffer
		private bool uploadSaved, uploadApplied, origUploadPersistent;

		private int origUploadSize;

		// network
		private AoTNetworking.RaotTransport transport;

		private float nextNetwork;

		private int networkApplied;

		private bool networkLogged;

		// FPS
		private readonly float[] frameTimes = new float[600];

		private int frameIndex, frameCount;

		private float fpsAvg, fps1Low, nextFpsCalc;

		public override void OnApplicationStart()
		{
			MelonPreferences_Category cat = MelonPreferences.CreateCategory("RaotPerf");
			msgFilter = cat.CreateEntry("MessageFilter", true, "While playing, answer WM_SETCURSOR and pass at most 10 WM_MOUSEMOVE per second");
			inputMergeHz = cat.CreateEntry("RawInputMergeHz", 500, "While playing, at most this many raw mouse messages per second reach the game; the movement of the rest is added to the next one. 0 = off");
			throttleScaler = cat.CreateEntry("ThrottleCanvasScaler", true, "While playing, run CanvasScaler every 16th frame unless the screen size changes");
			camMouseOff = cat.CreateEntry("CameraMouseEventsOff", true, "Turn off the cameras' OnMouse raycasts while playing");
			uploadBuffer = cat.CreateEntry("LargeUploadBuffer", true, "Use a persistent 64 MB async texture upload buffer");
			networkUpdateMs = cat.CreateEntry("NetworkUpdateMs", 5, "How often the network thread checks for packets (ms). 15 = game default");
			MelonPreferences_Entry<string> key = cat.CreateEntry("MenuKey", "F8", "Key for the status box (UnityEngine.KeyCode name)");
			if (Enum.TryParse(key.Value, true, out KeyCode parsed))
			{
				menuKey = parsed;
			}
			GraphicsDeviceType api = SystemInfo.graphicsDeviceType;
			LoggerInstance.Msg($"RaotPerf {Info.Version} | graphics API: {api} | status key: {menuKey}");
			if (api != GraphicsDeviceType.Direct3D11)
			{
				LoggerInstance.Warning("This mod is made for DirectX 11; the game is running on " + api + ".");
			}
		}

		public override void OnSceneWasLoaded(int buildIndex, string sceneName)
		{
			inMatch = sceneName != "Persistent" && sceneName != "MainMenu";
			if (selfTest && sceneName == "MainMenu" && selfTestAt < 0f)
			{
				selfTestAt = Time.unscaledTime + 10f;
			}
		}

		public override void OnUpdate()
		{
			Native.FrameTick?.Invoke();
			float now = Time.unscaledTime;
			RecordFrame(now);
			if (Input.GetKeyDown(menuKey))
			{
				menuOpen = !menuOpen;
			}
			if (!nativeTried)
			{
				nativeTried = true;
				string error = Native.Load(Path.Combine(MelonUtils.GameDirectory, "RaotPerfNative.dll"));
				if (error == null)
				{
					LoggerInstance.Msg("RaotPerfNative.dll loaded.");
				}
				else
				{
					LoggerInstance.Warning("RaotPerfNative.dll " + error + " (message filter, mouse merging and CanvasScaler throttle are off)");
				}
			}
			try
			{
				bool playing = inMatch && !Cursor.visible && Cursor.lockState == CursorLockMode.Locked;
				UpdateNative(now, playing);
				ApplyUploadBuffer(uploadBuffer.Value);
				if (now >= nextNetwork)
				{
					nextNetwork = now + 1f;
					ApplyNetworkUpdateTime();
				}
				if (now >= nextEventMask)
				{
					nextEventMask = now + 0.5f;
					ApplyCameraEventMask(camMouseOff.Value && playing);
				}
			}
			catch (Exception e)
			{
				// Logged once per message so a repeating error can't flood the console.
				if (lastUpdateError != e.Message)
				{
					lastUpdateError = e.Message;
					LoggerInstance.Error("OnUpdate: " + e.Message + "\n" + e.StackTrace);
				}
			}
			if (selfTestAt > 0f && now >= selfTestAt)
			{
				selfTestAt = float.MaxValue;
				LoggerInstance.Msg($"[SelfTest] native {Native.Loaded} | window hook {windowHooked} | filter {sentFilter} | mouse merge {sentMerge}->{mergeResult} | CanvasScaler slot {scalerSlot} | upload buffer {QualitySettings.asyncUploadBufferSize} MB persistent {QualitySettings.asyncUploadPersistentBuffer} | network {networkApplied} ms | FPS {fpsAvg:F0}");
				Application.Quit();
			}
		}

		private void UpdateNative(float now, bool playing)
		{
			if (!Native.Loaded)
			{
				return;
			}
			if (!windowHooked && now >= nextHookTry)
			{
				nextHookTry = now + 1f;
				IntPtr hwnd = Native.GetGameHwnd();
				if (hwnd != IntPtr.Zero)
				{
					int r = Native.HookWndProc(hwnd);
					windowHooked = r == 1;
					LoggerInstance.Msg($"Window message hook: {r}");
				}
			}
			int filter = msgFilter.Value ? 3 : 0;
			int cursor = (Cursor.visible ? 0 : 1) | ((Cursor.lockState == CursorLockMode.Locked) ? 2 : 0);
			if (filter != sentFilter || cursor != sentCursor)
			{
				Native.SetMsgFilter(filter, cursor);
				sentFilter = filter;
				sentCursor = cursor;
			}
			if (!windowHooked)
			{
				return;
			}
			int merge = (inputMergeHz.Value > 0) ? Math.Max(100, Math.Min(2000, inputMergeHz.Value)) : 0;
			if (merge != sentMerge)
			{
				mergeResult = Native.SetInputMerge(merge);
				sentMerge = merge;
				LoggerInstance.Msg($"Raw mouse input merging: {(merge > 0 ? merge + "/s" : "off")} -> {mergeResult}");
				if (merge > 0 && mergeResult < 0)
				{
					inputMergeHz.Value = 0;
				}
			}
			if (scalerSlot == -99)
			{
				scalerSlot = Native.ThrottleUpdate("UnityEngine.UI", "CanvasScaler", "Canvas_preWillRenderCanvases");
				LoggerInstance.Msg($"CanvasScaler throttle hook: {scalerSlot}");
			}
			if (Screen.width != screenW || Screen.height != screenH)
			{
				screenW = Screen.width;
				screenH = Screen.height;
				screenChangedAt = now;
			}
			int every = (scalerSlot >= 0 && throttleScaler.Value && playing && now - screenChangedAt > 2f) ? ScalerEvery : 0;
			if (scalerSlot >= 0 && every != sentScaler)
			{
				Native.SetThrottle(scalerSlot, every);
				sentScaler = every;
			}
		}

		// Unity raycasts from every camera every frame for OnMouse events; not needed while the cursor is locked.
		private void ApplyCameraEventMask(bool off)
		{
			if (!off && !eventMasksOff)
			{
				return;
			}
			// Reading the camera list itself can throw while a camera is being destroyed, so it is guarded too.
			UnhollowerBaseLib.Il2CppReferenceArray<Camera> cams;
			int count;
			try
			{
				cams = Camera.allCameras;
				count = cams?.Length ?? 0;
			}
			catch (Exception e)
			{
				WarnEventMask(e);
				return;
			}
			for (int i = 0; i < count; i++)
			{
				try
				{
					Camera c = cams[i];
					if (c == null || c.WasCollected)
					{
						continue;
					}
					if (off)
					{
						int mask = c.eventMask;
						if (mask != 0)
						{
							savedEventMasks[c.Pointer] = mask;
							c.eventMask = 0;
						}
					}
					else if (savedEventMasks.TryGetValue(c.Pointer, out int mask))
					{
						c.eventMask = mask;
					}
				}
				catch (Exception e)
				{
					// cameras destroyed during a map change or respawn
					WarnEventMask(e);
				}
			}
			if (!off)
			{
				savedEventMasks.Clear();
			}
			eventMasksOff = off;
		}

		private void WarnEventMask(Exception e)
		{
			if (!eventMaskWarned)
			{
				eventMaskWarned = true;
				LoggerInstance.Warning("Camera mouse raycasts: " + e.Message);
			}
		}

		// The network thread sleeps NetworkUpdateMs between polls (the game uses 15). Local timing only.
		private void ApplyNetworkUpdateTime()
		{
			try
			{
				int ms = Math.Max(1, Math.Min(15, networkUpdateMs.Value));
				if (transport == null || transport.WasCollected)
				{
					transport = UnityEngine.Object.FindObjectOfType<AoTNetworking.RaotTransport>();
				}
				if (transport == null)
				{
					return;
				}
				if (transport.updateTime != ms)
				{
					transport.updateTime = ms;
				}
				var client = transport.client;
				if (client != null && client.NetManager != null && client.NetManager.UpdateTime != ms)
				{
					client.NetManager.UpdateTime = ms;
				}
				var server = transport.server;
				if (server != null && server.NetManager != null && server.NetManager.UpdateTime != ms)
				{
					server.NetManager.UpdateTime = ms;
				}
				networkApplied = ms;
				if (!networkLogged)
				{
					networkLogged = true;
					LoggerInstance.Msg($"Network update interval: {ms} ms (game default 15 ms)");
				}
			}
			catch (Exception e)
			{
				if (!networkLogged)
				{
					networkLogged = true;
					LoggerInstance.Warning("Network update interval: " + e.Message);
				}
			}
		}

		// With the default 4 MB buffer Unity creates and frees a temporary buffer for every larger upload.
		private void ApplyUploadBuffer(bool on)
		{
			if (!uploadSaved)
			{
				uploadSaved = true;
				origUploadSize = QualitySettings.asyncUploadBufferSize;
				origUploadPersistent = QualitySettings.asyncUploadPersistentBuffer;
			}
			if (on == uploadApplied)
			{
				return;
			}
			uploadApplied = on;
			QualitySettings.asyncUploadPersistentBuffer = on || origUploadPersistent;
			QualitySettings.asyncUploadBufferSize = on ? Math.Max(origUploadSize, 64) : origUploadSize;
		}

		private void RecordFrame(float now)
		{
			frameTimes[frameIndex] = Time.unscaledDeltaTime;
			frameIndex = (frameIndex + 1) % frameTimes.Length;
			if (frameCount < frameTimes.Length)
			{
				frameCount++;
			}
			if (now < nextFpsCalc || frameCount < 10)
			{
				return;
			}
			nextFpsCalc = now + 0.5f;
			float[] sorted = new float[frameCount];
			Array.Copy(frameTimes, sorted, frameCount);
			float sum = 0f;
			foreach (float f in sorted)
			{
				sum += f;
			}
			fpsAvg = frameCount / Math.Max(sum, 1e-6f);
			Array.Sort(sorted);
			fps1Low = 1f / Math.Max(sorted[Math.Min(sorted.Length - 1, (int)(sorted.Length * 0.99f))], 1e-6f);
		}

		public override void OnGUI()
		{
			if (!menuOpen)
			{
				return;
			}
			string merge = (sentMerge > 0 && mergeResult == 1) ? (sentMerge + "/s") : "off";
			string scaler = (scalerSlot < 0) ? "unavailable" : ((sentScaler > 0) ? "every " + ScalerEvery + " frames" : "every frame (menu)");
			string text =
				$"RaotPerf {Info.Version}   [{menuKey}]\n" +
				$"FPS {fpsAvg:F0}   1% low: {fps1Low:F0}\n" +
				$"Graphics API: {SystemInfo.graphicsDeviceType}\n" +
				$"Message filter: {(windowHooked && msgFilter.Value ? "on" : "off")}\n" +
				$"Raw mouse merging: {merge}\n" +
				$"CanvasScaler: {scaler}\n" +
				$"Camera mouse raycasts: {(eventMasksOff ? "off" : "on")}\n" +
				$"Upload buffer: {QualitySettings.asyncUploadBufferSize} MB\n" +
				$"Network interval: {(networkApplied > 0 ? networkApplied + " ms" : "-")}";
			GUI.Box(new Rect(20f, 20f, 360f, 180f), GUIContent.none);
			GUI.Label(new Rect(32f, 28f, 340f, 170f), text);
		}
	}
}
