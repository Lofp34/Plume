import assert from 'node:assert/strict'
import {dictionary,shorten,Take} from '../public/diction.js'
const correct=dictionary([{from:'espace vert',to:'EspaceVert'},{from:'mer bleue',to:'MerBleue'},{from:'mer',to:'eau'},{from:'EspaceVert',to:'certification'},{from:'c++',to:'C++'},{from:"l'exemple",to:"l’essai"},{from:'a.b',to:'$&'},{from:'CHAT',to:'chien',enabled:false}])
assert.equal(correct('espace vert, ESPACE VERT et espace vert'), 'EspaceVert, EspaceVert et EspaceVert')
assert.equal(correct('Chat et espace verts, c++ et a.b'), 'Chat et espace verts, C++ et $&')
assert.equal(correct('Mer bleue et mer, L’exemple.'),'MerBleue et eau, l’essai.')
assert.equal(shorten('Bonjour, ma belle équipe !'),'Bonjour, ma belle')
assert.equal(shorten('Bonjour. Je suis prêt !',true),'Bonjour.')
const t=new Take(correct)
t.update('Merci espace vert demain.',0)
t.frames=5
assert(t.erase())
t.update('ancienne hypothèse',0)
assert.equal(t.text,'Merci EspaceVert')
t.update('ce soir',1)
assert.equal(t.text,'Merci EspaceVert ce soir')
assert.deepEqual(await t.finish(new Float32Array(11),a=>a.length===11?'Merci espace vert demain ce soir':'ce soir',()=>{}), {raw:'Merci espace vert demain ce soir',text:'Merci EspaceVert ce soir'})
console.log('Lexique, priorités, effacement et relecture OK')
