import unittest
from hidden_content_audit import terrain_preview

class TerrainPreviewTests(unittest.TestCase):
    def setUp(self):
        self.war = {'planetInfos':[{'index':100,'settingsHash':123},{'index':101,'settingsHash':456}]}
        self.cat = {'build':26926980,'planets':[{'key':'synthetic-coniferous','settingsHash':789}]}

    def test_preview_is_read_only(self):
        r = terrain_preview(self.war,self.cat,100,'synthetic-coniferous')
        self.assertEqual(r['candidateSettingsHash'],789)
        self.assertEqual(self.war['planetInfos'][0]['settingsHash'],123)
        self.assertEqual(self.war['planetInfos'][1]['settingsHash'],456)

    def test_wrong_build(self):
        self.cat['build']=1
        with self.assertRaises(ValueError): terrain_preview(self.war,self.cat,100,'synthetic-coniferous')

    def test_missing_hash(self):
        self.cat['planets'][0]['settingsHash']=None
        with self.assertRaises(ValueError): terrain_preview(self.war,self.cat,100,'synthetic-coniferous')

    def test_ambiguous_source(self):
        self.cat['planets']*=2
        with self.assertRaises(ValueError): terrain_preview(self.war,self.cat,100,'synthetic-coniferous')

    def test_missing_target(self):
        with self.assertRaises(ValueError): terrain_preview(self.war,self.cat,102,'synthetic-coniferous')

if __name__=='__main__': unittest.main()
