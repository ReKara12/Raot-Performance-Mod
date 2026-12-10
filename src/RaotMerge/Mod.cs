using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using MelonLoader;
using UnhollowerBaseLib;
using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.SceneManagement;

[assembly: MelonInfo(typeof(RaotMerge.Mod), "RaotMerge", "0.1.0", "RaotPerf")]
[assembly: MelonGame("RoarkInc", "raot")]

namespace RaotMerge
{
	// Static mesh merging. When a map loads, Mods\RaotMerge\<map>.rmerge lists the renderers of the game's static
	// batches it replaces. Only if every one of them matches are the merged meshes added and the originals disabled.
	// Turn off: [RaotMerge] Enabled = false in UserData\MelonPreferences.cfg, or the -raotmerge-off launch option.
	public class Mod : MelonMod
	{
		internal static MelonLogger.Instance Log;

		private MelonPreferences_Entry<bool> enabled;

		private bool disabledByArg;

		private readonly Dictionary<string, List<Mesh>> createdMeshes = new Dictionary<string, List<Mesh>>();

		internal static string DataDir => Path.Combine(MelonUtils.GameDirectory, "Mods", "RaotMerge");

		public override void OnApplicationStart()
		{
			Log = LoggerInstance;
			var cat = MelonPreferences.CreateCategory("RaotMerge");
			enabled = cat.CreateEntry("Enabled", true, "Static mesh merging on");
			disabledByArg = Array.IndexOf(Environment.GetCommandLineArgs(), "-raotmerge-off") >= 0;
			Log.Msg($"RaotMerge {Info.Version} | enabled={enabled.Value && !disabledByArg} | data {DataDir}");
		}

		public override void OnSceneWasLoaded(int buildIndex, string sceneName)
		{
			if (!enabled.Value || disabledByArg)
			{
				return;
			}
			string file = Path.Combine(DataDir, sceneName + ".rmerge");
			if (!File.Exists(file))
			{
				return;
			}
			try
			{
				List<Mesh> meshes = Merger.Apply(sceneName, file);
				if (meshes != null)
				{
					createdMeshes[sceneName] = meshes;
				}
			}
			catch (Exception e)
			{
				Log.Error($"{sceneName}: merge failed, map left unchanged: {e}");
			}
		}

		public override void OnSceneWasUnloaded(int buildIndex, string sceneName)
		{
			// meshes created at runtime are not unloaded with the scene
			if (createdMeshes.TryGetValue(sceneName, out List<Mesh> list))
			{
				foreach (Mesh m in list)
				{
					if (m != null)
					{
						UnityEngine.Object.Destroy(m);
					}
				}
				createdMeshes.Remove(sceneName);
			}
		}
	}

	internal static class Merger
	{
		private struct Entry
		{
			public string mesh;
			public int first;
			public int count;
			public int[] idxCount;
			public int[] idxStart;
		}

		public static List<Mesh> Apply(string sceneName, string file)
		{
			var sw = Stopwatch.StartNew();
			Scene scene = SceneManager.GetSceneByName(sceneName);
			using (var br = new BinaryReader(new BufferedStream(File.OpenRead(file), 1 << 20)))
			{
				if (br.ReadByte() != 'R' || br.ReadByte() != 'M' || br.ReadByte() != 'R' || br.ReadByte() != 'G')
				{
					throw new InvalidDataException("not an rmerge file");
				}
				int version = br.ReadInt32();
				if (version != 1)
				{
					throw new InvalidDataException("unsupported version " + version);
				}
				br.ReadString();
				int n = br.ReadInt32();
				var entries = new Entry[n];
				for (int i = 0; i < n; i++)
				{
					var e = new Entry { mesh = NormName(br.ReadString()), first = br.ReadInt32(), count = br.ReadInt32() };
					e.idxCount = new int[e.count];
					e.idxStart = new int[e.count];
					for (int s = 0; s < e.count; s++)
					{
						e.idxCount[s] = br.ReadInt32();
						e.idxStart[s] = br.ReadInt32();
					}
					entries[i] = e;
				}

				// the game's static batch renderers, keyed by combined mesh name | first submesh
				var map = new Dictionary<string, MeshRenderer>();
				var dup = new HashSet<string>();
				foreach (MeshRenderer r in UnityEngine.Object.FindObjectsOfType<MeshRenderer>())
				{
					if (r.gameObject.scene.handle != scene.handle)
					{
						continue;
					}
					MeshFilter mf = r.GetComponent<MeshFilter>();
					Mesh m = mf != null ? mf.sharedMesh : null;
					if (m == null)
					{
						continue;
					}
					string key = m.name + "|" + r.subMeshStartIndex;
					if (map.ContainsKey(key))
					{
						dup.Add(key);
					}
					map[key] = r;
				}

				var rs = new MeshRenderer[n];
				int bad = 0;
				for (int i = 0; i < n; i++)
				{
					Entry e = entries[i];
					string key = e.mesh + "|" + e.first;
					string why = null;
					if (!map.TryGetValue(key, out MeshRenderer r))
					{
						why = "not found";
					}
					else if (dup.Contains(key))
					{
						why = "more than one match";
					}
					else if (!r.enabled)
					{
						why = "renderer disabled";
					}
					else if (r.sharedMaterials.Length != e.count)
					{
						why = "different material count";
					}
					else
					{
						Mesh m = r.GetComponent<MeshFilter>().sharedMesh;
						for (int s = 0; s < e.count && why == null; s++)
						{
							if (e.first + s >= m.subMeshCount || m.GetIndexCount(e.first + s) != e.idxCount[s] || m.GetIndexStart(e.first + s) != e.idxStart[s])
							{
								why = "different submesh data";
							}
						}
					}
					if (why != null)
					{
						if (bad < 5)
						{
							Mod.Log.Warning($"{sceneName}: {key} -> {why}");
						}
						bad++;
					}
					rs[i] = r;
				}
				if (bad > 0)
				{
					Mod.Log.Warning($"{sceneName}: {bad}/{n} renderers did not match, map NOT changed.");
					return null;
				}

				int mc = br.ReadInt32();
				var created = new List<Mesh>(mc);
				long verts = 0, tris = 0;
				for (int k = 0; k < mc; k++)
				{
					int tIdx = br.ReadInt32();
					int slot = br.ReadInt32();
					int vc = br.ReadInt32();
					byte flags = br.ReadByte();
					var dims = new byte[4];
					for (int ch = 0; ch < 4; ch++)
					{
						dims[ch] = br.ReadByte();
					}
					var mesh = new Mesh { name = "RaotMerge_" + k };
					if (vc > 65535)
					{
						mesh.indexFormat = IndexFormat.UInt32;
					}
					float[] f = ReadFloats(br, vc * 3);
					mesh.vertices = (Il2CppStructArray<Vector3>)(ToV3(f, vc));
					if ((flags & 1) != 0)
					{
						mesh.normals = (Il2CppStructArray<Vector3>)(ToV3(ReadFloats(br, vc * 3), vc));
					}
					if ((flags & 2) != 0)
					{
						float[] t = ReadFloats(br, vc * 4);
						var tan = new Vector4[vc];
						for (int i = 0; i < vc; i++)
						{
							tan[i] = new Vector4(t[i * 4], t[i * 4 + 1], t[i * 4 + 2], t[i * 4 + 3]);
						}
						mesh.tangents = (Il2CppStructArray<Vector4>)(tan);
					}
					if ((flags & 4) != 0)
					{
						byte[] c = br.ReadBytes(vc * 4);
						var col = new Color32[vc];
						for (int i = 0; i < vc; i++)
						{
							col[i] = new Color32(c[i * 4], c[i * 4 + 1], c[i * 4 + 2], c[i * 4 + 3]);
						}
						mesh.colors32 = (Il2CppStructArray<Color32>)(col);
					}
					for (int ch = 0; ch < 4; ch++)
					{
						int d = dims[ch];
						if (d == 0)
						{
							continue;
						}
						float[] u = ReadFloats(br, vc * d);
						if (d == 2)
						{
							var uv = new Vector2[vc];
							for (int i = 0; i < vc; i++)
							{
								uv[i] = new Vector2(u[i * 2], u[i * 2 + 1]);
							}
							var arr = (Il2CppStructArray<Vector2>)(uv);
							if (ch == 0) mesh.uv = arr;
							else if (ch == 1) mesh.uv2 = arr;
							else if (ch == 2) mesh.uv3 = arr;
							else mesh.uv4 = arr;
						}
						else
						{
							var list = new Il2CppSystem.Collections.Generic.List<Vector4>(vc);
							for (int i = 0; i < vc; i++)
							{
								list.Add(new Vector4(u[i * d], d > 1 ? u[i * d + 1] : 0f, d > 2 ? u[i * d + 2] : 0f, d > 3 ? u[i * d + 3] : 0f));
							}
							mesh.SetUVs(ch, list);
						}
					}
					int ic = br.ReadInt32();
					var idx = new int[ic];
					Buffer.BlockCopy(br.ReadBytes(ic * 4), 0, idx, 0, ic * 4);
					mesh.triangles = (Il2CppStructArray<int>)(idx);
					mesh.RecalculateBounds();
					mesh.UploadMeshData(true);
					created.Add(mesh);
					verts += vc;
					tris += ic / 3;

					MeshRenderer t0 = rs[tIdx];
					var go = new GameObject("RaotMerge_" + k);
					SceneManager.MoveGameObjectToScene(go, scene);
					go.layer = t0.gameObject.layer;
					go.AddComponent<MeshFilter>().sharedMesh = mesh;
					MeshRenderer nr = go.AddComponent<MeshRenderer>();
					nr.sharedMaterial = t0.sharedMaterials[slot];
					nr.shadowCastingMode = t0.shadowCastingMode;
					nr.receiveShadows = t0.receiveShadows;
					nr.lightProbeUsage = t0.lightProbeUsage;
					nr.reflectionProbeUsage = t0.reflectionProbeUsage;
					nr.motionVectorGenerationMode = t0.motionVectorGenerationMode;
					nr.allowOcclusionWhenDynamic = t0.allowOcclusionWhenDynamic;
					nr.renderingLayerMask = t0.renderingLayerMask;
				}
				foreach (MeshRenderer r in rs)
				{
					r.enabled = false;
				}
				Mod.Log.Msg($"{sceneName}: {n} renderers -> {mc} merged ({verts} vertices, {tris} triangles), {sw.ElapsedMilliseconds} ms");
				return created;
			}
		}

		// The exported names have ':' replaced with '_' and "_0", "_1"... added to duplicates; map back to the in-game name.
		private static string NormName(string n)
		{
			n = n.Replace("(root_ scene)", "(root: scene)");
			var m = System.Text.RegularExpressions.Regex.Match(n, @"^(Combined Mesh \(root: scene\)(?: \d+)?)_\d+$");
			return m.Success ? m.Groups[1].Value : n;
		}

		private static float[] ReadFloats(BinaryReader br, int count)
		{
			var f = new float[count];
			Buffer.BlockCopy(br.ReadBytes(count * 4), 0, f, 0, count * 4);
			return f;
		}

		private static Vector3[] ToV3(float[] f, int n)
		{
			var v = new Vector3[n];
			for (int i = 0; i < n; i++)
			{
				v[i] = new Vector3(f[i * 3], f[i * 3 + 1], f[i * 3 + 2]);
			}
			return v;
		}
	}
}
